import Foundation

/// The extension that connects pi and OMP (oh-my-pi, a fork of pi) to Mimamori. Their hooks are
/// TypeScript modules, not shell commands, so instead of a curl command this is a small extension
/// that posts the same events to the socket, by Mimamori's plain names, from inside the agent.
/// Both share the extension API; what only OMP has (subagents, approvals, session switches) is
/// simply never heard from pi.
public enum PiExtension {
    public enum Host: Sendable, CaseIterable {
        case pi, omp

        public var agent: AgentKind { self == .pi ? .pi : .omp }

        /// Where the agent looks for extensions of your own, with `~` for your home folder.
        public var file: String { self == .pi ? "~/.pi/agent/extensions/mimamori.ts" : "~/.omp/agent/extensions/mimamori.ts" }
    }

    /// The agents' own names for the events the extension listens to.
    public static let events = [
        "session_start", "session_switch", "before_agent_start", "agent_start", "tool_call",
        "tool_approval_requested", "tool_approval_resolved", "tool_result", "agent_end", "session_shutdown",
    ]

    /// The events it posts: Mimamori's plain names, and Claude Code's SubagentStop for a subagent's end.
    public static let postedEvents = [
        "session_start", "turn_start", "tool_start", "tool_end", "tool_failed", "needs_permission",
        "permission_granted", "permission_denied", "turn_end", "turn_failed", "session_end", "tasks_changed", "SubagentStop",
    ]

    /// The extension's source for `host`, posting to `socketPath`: as a path under the home folder
    /// when it is in `home`, so the file moves between Macs and users.
    public static func source(for host: Host, socketPath: String, home: String = HookCommand.defaultHome) -> String {
        let socket: String
        if !home.isEmpty, socketPath.hasPrefix(home + "/") {
            socket = "join(homedir(), \(literal(String(socketPath.dropFirst(home.count + 1)))))"
        } else {
            socket = literal(socketPath)
        }
        return template.replacingOccurrences(of: "__SOCKET__", with: socket)
            .replacingOccurrences(of: "__NAME__", with: host.agent.displayName)
            .replacingOccurrences(of: "__AGENT__", with: host.agent.id)
    }

    /// A string as a JavaScript literal: JSON's quoting is valid there.
    static func literal(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static let template = #"""
    // Reports this __NAME__ session to Mimamori, which shows what your agents are doing in each worktree.
    // Set up from Mimamori's Settings › Agents › Other Agents. Delete this file to stop.
    import { existsSync } from "node:fs";
    import { request } from "node:http";
    import { homedir } from "node:os";
    import { join, resolve } from "node:path";

    const SOCKET = __SOCKET__;
    const ADDRESS = "/event?agent=__AGENT__";
    // Inputs Mimamori reads to say what a step does. File contents and edits stay here.
    const INPUTS = ["path", "file_path", "command", "pattern", "url", "description", "prompt", "query", "question", "title"];
    // OMP's ask puts its questions in one HTML form, which Mimamori reads to show them.
    const FORM_LIMIT = 30000;

    let queue: Promise<unknown> = Promise.resolve();
    let pending = 0;
    // By folder, the session working there: a subagent works in its parent's folder, and one
    // process can run several sessions (Orca's chats run in one OMP).
    const mainSessions = new Map<string, string>();
    // By session, the prompt that starts its next turn.
    const prompts = new Map<string, string>();
    // By session, its background jobs as last posted, and what checks on them while it waits:
    // a job can end with no event of the agent's to say so.
    const postedJobs = new Map<string, string>();
    const jobWatches = new Map<string, ReturnType<typeof setInterval>>();
    // OMP asks its host to approve a call, and a host that allows everything (Orca's bypass
    // permissions) answers within milliseconds. A request still open after this long waits on you.
    const APPROVAL_DELAY = 1500;
    // By call, a request not yet answered: its session, and whether Mimamori was told of it.
    const approvals = new Map<string, { session?: string; timer: ReturnType<typeof setTimeout>; posted: boolean }>();

    // Posts over the socket with node:http, which both Node (pi) and Bun (OMP) have. Settles
    // whatever happens, within a second.
    function send(body: string): Promise<void> {
      return new Promise(resolve => {
        const req = request({
          socketPath: SOCKET,
          path: ADDRESS,
          method: "POST",
          headers: { "Content-Type": "application/json", "Content-Length": Buffer.byteLength(body) },
          timeout: 1000,
        }, res => {
          res.resume();
          res.on("end", () => resolve());
          res.on("error", () => resolve());
        });
        req.on("timeout", () => req.destroy());
        req.on("error", () => resolve());
        req.on("close", () => resolve());
        req.end(body);
      });
    }

    // One event at a time, so they arrive in order. Never awaited and never throws, so the agent
    // carries on the same whether Mimamori runs or not.
    function post(body: Record<string, unknown>): void {
      if (pending >= 50) return;
      pending++;
      queue = queue
        .then(() => send(JSON.stringify(body)))
        .catch(() => {})
        .finally(() => { pending--; });
    }

    // Waits for the events sent so far, a second at most. At the end of a turn or session the
    // agent may exit straight after (pi's print mode does), and it waits for a handler's promise.
    function flush(): Promise<void> {
      return Promise.race([queue.then(() => {}, () => {}), new Promise<void>(resolve => setTimeout(resolve, 1000))]);
    }

    function isSub(ctx: any): boolean {
      return ctx?.agent?.kind === "sub";
    }

    function sessionId(ctx: any): string | undefined {
      try { return ctx?.sessionManager?.getSessionId?.() || undefined; } catch { return undefined; }
    }

    // OMP's background jobs (a command it moved to the background, …), listed as Claude Code lists
    // its own in background_tasks. Subagents are left out: their own events tell of them. pi has
    // no jobs, and undefined leaves the field out.
    function jobs(ctx: any): Record<string, unknown>[] | undefined {
      let snapshot: any;
      try { snapshot = ctx?.getAsyncJobSnapshot?.(); } catch { return undefined; }
      if (!Array.isArray(snapshot?.running)) return undefined;
      return snapshot.running
        .filter((job: any) => typeof job?.id === "string" && !job.agentId)
        .map((job: any) => ({ id: job.id, type: "shell", status: "running", description: job.intent || job.label }));
    }

    function jobKey(list: Record<string, unknown>[]): string {
      return list.map(job => job.id).join(",");
    }

    function unwatchJobs(id: string): void {
      const timer = jobWatches.get(id);
      if (timer !== undefined) clearInterval(timer);
      jobWatches.delete(id);
    }

    // While jobs run, checks on them every few seconds, and posts the list when it changes: the
    // agent waiting on them sends nothing until one wakes it, if it does.
    function watchJobs(id: string, ctx: any): void {
      if (jobWatches.has(id)) return;
      const timer = setInterval(() => {
        const list = sessionId(ctx) === id ? jobs(ctx) : undefined;
        if (list === undefined) { unwatchJobs(id); return; }
        if (jobKey(list) !== postedJobs.get(id)) {
          postedJobs.set(id, jobKey(list));
          post({ event: "tasks_changed", session_id: id, cwd: ctx?.cwd, background_tasks: list });
        }
        if (list.length === 0) unwatchJobs(id);
      }, 5000);
      (timer as any).unref?.();
      jobWatches.set(id, timer);
    }

    // A turn or session that ended leaves no request to tell of: one heard later would outlast it.
    function forgetApprovals(id: string | undefined): void {
      for (const [key, entry] of approvals) {
        if (entry.posted || (id !== undefined && entry.session !== id)) continue;
        clearTimeout(entry.timer);
        approvals.delete(key);
      }
    }

    // A subagent's steps belong to the session that started it, marked with the subagent's id.
    // The session's own events carry its background jobs.
    function base(event: string, ctx: any): Record<string, unknown> {
      if (!isSub(ctx)) {
        const id = sessionId(ctx);
        const list = jobs(ctx);
        if (id && list) {
          postedJobs.set(id, jobKey(list));
          if (list.length > 0) watchJobs(id, ctx);
        }
        return { event, session_id: id, cwd: ctx?.cwd, background_tasks: list };
      }
      const main = typeof ctx?.cwd === "string" ? mainSessions.get(ctx.cwd) : undefined;
      return { event, session_id: main ?? sessionId(ctx), cwd: ctx?.cwd, agent_id: ctx.agent.id, agent_type: ctx.agent.name };
    }

    function inputs(input: unknown, tool?: string): Record<string, unknown> {
      const out: Record<string, unknown> = {};
      if (!input || typeof input !== "object") return out;
      for (const key of INPUTS) {
        const value = (input as Record<string, unknown>)[key];
        if (typeof value === "string") out[key] = value.slice(0, 8000);
      }
      const form = (input as Record<string, unknown>).html;
      if (tool === "ask" && typeof form === "string") out.html = form.slice(0, FORM_LIMIT);
      return out;
    }

    // The file an edit of OMP's names in its patch's first line ("@@:open path", "[path#hash]" or
    // "*** Update File: path"), if it is there: the name can be shortened, and a new file is known
    // once the edit ends. Nothing else of the patch leaves here.
    function namedFile(patch: unknown, cwd: unknown): string | undefined {
      if (typeof patch !== "string" || typeof cwd !== "string") return undefined;
      const line = patch.slice(0, 4000).trimStart().replace(/^\*\*\* Begin Patch\s+/, "").split("\n", 1)[0].trim();
      const name = /^(?:@@:open |\*\*\* Update File: )(.+)$/.exec(line)?.[1] ?? /^\[(.+?)(?:#[0-9A-Za-z]+)?\]$/.exec(line)?.[1];
      try { return name && existsSync(resolve(cwd, name.trim())) ? name.trim() : undefined; } catch { return undefined; }
    }

    // The file an edit changed, as its result says: the first, when it changed several.
    function editedFile(details: any): string | undefined {
      const path = details?.path ?? details?.perFileResults?.[0]?.path;
      return typeof path === "string" && path ? path : undefined;
    }

    function text(content: unknown): string | undefined {
      if (!Array.isArray(content)) return undefined;
      const block = content.find((item: any) => item?.type === "text" && typeof item.text === "string");
      return block ? String(block.text).slice(0, 2000) : undefined;
    }

    // Notes the session working in the folder, for its subagents' steps.
    function remember(ctx: any): string | undefined {
      const id = sessionId(ctx);
      if (id && typeof ctx?.cwd === "string") mainSessions.set(ctx.cwd, id);
      return id;
    }

    export default function mimamori(pi: any) {
      pi.on("session_start", (_event: any, ctx: any) => {
        if (isSub(ctx)) return;
        remember(ctx);
        post(base("session_start", ctx));
      });

      // OMP's /new, /resume and /fork: the session before it closes, another opens. pi ends the
      // session and starts another instead.
      pi.on("session_switch", (_event: any, ctx: any) => {
        if (isSub(ctx)) return;
        const before = typeof ctx?.cwd === "string" ? mainSessions.get(ctx.cwd) : undefined;
        if (before && before !== sessionId(ctx)) post({ event: "session_end", session_id: before, cwd: ctx?.cwd });
        remember(ctx);
        post(base("session_start", ctx));
      });

      // OMP says "revive" when it wakes a parked subagent; pi gives no reason.
      pi.on("before_agent_start", (event: any, ctx: any) => {
        const id = sessionId(ctx);
        if (!isSub(ctx) && id && event?.reason !== "revive" && typeof event?.prompt === "string") prompts.set(id, event.prompt);
      });

      pi.on("agent_start", (_event: any, ctx: any) => {
        if (isSub(ctx)) return;
        const id = remember(ctx);
        post({ ...base("turn_start", ctx), prompt: id ? prompts.get(id) : undefined });
        if (id) prompts.delete(id);
      });

      pi.on("tool_call", (event: any, ctx: any) => {
        const input = inputs(event.input, event.toolName);
        if (event.toolName === "edit") input.path ??= namedFile(event.input?.input, ctx?.cwd);
        post({ ...base("tool_start", ctx), tool_name: event.toolName, tool_use_id: event.toolCallId, tool_input: input });
      });

      pi.on("tool_approval_requested", (event: any, ctx: any) => {
        const key = String(event.toolCallId ?? event.approvalId);
        const body = { ...base("needs_permission", ctx), tool_name: event.toolName, tool_use_id: event.toolCallId, message: event.reason };
        const entry = { session: body.session_id as string | undefined, posted: false, timer: setTimeout(() => {
          entry.posted = true;
          post(body);
        }, APPROVAL_DELAY) };
        approvals.set(key, entry);
      });

      // Answered at once, Mimamori never hears of it; answered later, it hears how.
      pi.on("tool_approval_resolved", (event: any, ctx: any) => {
        const key = String(event.toolCallId ?? event.approvalId);
        const entry = approvals.get(key);
        if (!entry) return;
        approvals.delete(key);
        clearTimeout(entry.timer);
        if (!entry.posted) return;
        post({
          ...base(event.approved ? "permission_granted" : "permission_denied", ctx),
          tool_name: event.toolName,
          tool_use_id: event.toolCallId,
          message: event.approved ? undefined : event.reason,
        });
      });

      pi.on("tool_result", (event: any, ctx: any) => {
        const input = inputs(event.input);
        if (event.toolName === "edit") input.path = editedFile(event.details) ?? input.path;
        post({
          ...base(event.isError ? "tool_failed" : "tool_end", ctx),
          tool_name: event.toolName,
          tool_use_id: event.toolCallId,
          tool_input: input,
          error: event.isError ? text(event.content) : undefined,
        });
      });

      pi.on("agent_end", (event: any, ctx: any) => {
        const last = Array.isArray(event?.messages) ? event.messages[event.messages.length - 1] : undefined;
        if (!event?.willContinue) forgetApprovals(sessionId(ctx));
        if (isSub(ctx)) {
          post({ ...base("SubagentStop", ctx), last_assistant_message: text(last?.content) });
          return;
        }
        // More work is on its way without you: the turn goes on. Waiting only on background jobs,
        // the turn is yours, and the jobs it posts say what's still running.
        if (event?.willContinue && !event?.awaitingAsyncWork) return;
        if (last?.stopReason === "error") {
          post({ ...base("turn_failed", ctx), error: last.errorMessage ?? "The turn ended on an error" });
        } else {
          post({ ...base("turn_end", ctx), last_assistant_message: text(last?.content) });
        }
        return flush();
      });

      pi.on("session_shutdown", (_event: any, ctx: any) => {
        if (isSub(ctx)) return;
        const id = sessionId(ctx);
        if (typeof ctx?.cwd === "string" && mainSessions.get(ctx.cwd) === id) mainSessions.delete(ctx.cwd);
        forgetApprovals(id);
        post(base("session_end", ctx));
        // After the last post, which would watch its jobs again.
        if (id) {
          prompts.delete(id);
          postedJobs.delete(id);
          unwatchJobs(id);
        }
        return flush();
      });
    }

    """#
}
