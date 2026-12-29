#!/usr/bin/env node
/**
 * Read-only Codex code-review runner using `codex app-server` with
 * `ephemeral: false` so every review thread is persisted with `source = 'vscode'`
 * into the shared `~/.codex/state_5.sqlite` and appears in Codex Desktop.
 *
 * Zero external dependencies (Node.js >= 20 built-ins only).
 * Progress streams to stderr; final review (markdown or --json) writes to stdout.
 */

import fs from "node:fs";
import path from "node:path";
import process from "node:process";
import readline from "node:readline";
import { execFileSync, spawn } from "node:child_process";

const VERSION = "0.1.0";
const SERVICE_NAME = "codex_app_review";

function logStderr(message) {
  process.stderr.write(`[codex-app-review] ${message}\n`);
}

function usage() {
  process.stderr.write(`Usage: node codex-app-review.mjs [options]

Run a read-only Codex code review through \`codex app-server\` with a persisted
thread (\`ephemeral: false\`, \`source = "vscode"\`) so the session shows up in
the Codex Desktop app.

Options:
  --cwd <dir>            Target repository/workspace directory (default: cwd)
  --mode <kind>          adversarial (default, uses turn/start) or native (uses review/start)
  --base <ref>           Review committed changes from <base>..<head> (or baseBranch in native)
  --head <ref>           Upper commit ref for adversarial range review (default: HEAD)
  --commit <sha>         Review a single commit
  --uncommitted          Review uncommitted working-tree changes
  --focus <text>         Inline focus/intent instructions for the review
  --focus-file <path>    Read focus/intent instructions from a UTF-8 file
  --prompt <text>        Custom review prompt (adversarial mode, or custom instructions in native)
  --prompt-file <path>   Read custom review prompt from a UTF-8 file
  --resume <thread-id>   Continue an existing Codex thread (keeps multi-round CR in one session)
  --title <text>         Thread title in Codex Desktop (default: auto-generated)
  --client-name <name>   Originator / clientInfo.name (default: codex-app-review)
  --model <model>        Optional Codex model override
  --effort <level>       Reasoning effort: none|minimal|low|medium|high|xhigh (adversarial mode)
  --no-git-root          Use --cwd as-is instead of resolving to git top-level
  --configured-sandbox   Use the sandbox from the Codex config (custom prompts only)
  --output-file <path>   Also write the final message to a UTF-8 file
  --json                 Emit a single structured JSON result to stdout
  -h, --help             Show this help
`);
}

function parseArgs(argv) {
  const opts = {
    cwd: process.cwd(),
    mode: "adversarial",
    base: null,
    head: null,
    commit: null,
    uncommitted: false,
    focus: null,
    focusFile: null,
    prompt: null,
    promptFile: null,
    resume: null,
    title: null,
    clientName: "codex-app-review",
    model: null,
    effort: null,
    noGitRoot: false,
    configuredSandbox: false,
    outputFile: null,
    json: false
  };

  const valueFlags = new Set([
    "--cwd",
    "--mode",
    "--base",
    "--head",
    "--commit",
    "--focus",
    "--focus-file",
    "--prompt",
    "--prompt-file",
    "--resume",
    "--title",
    "--client-name",
    "--model",
    "--effort",
    "--output-file"
  ]);

  const validEfforts = new Set(["none", "minimal", "low", "medium", "high", "xhigh"]);

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "-h" || arg === "--help") {
      usage();
      process.exit(2);
    }
    if (arg === "--uncommitted") {
      opts.uncommitted = true;
      continue;
    }
    if (arg === "--no-git-root") {
      opts.noGitRoot = true;
      continue;
    }
    if (arg === "--configured-sandbox") {
      opts.configuredSandbox = true;
      continue;
    }
    if (arg === "--json") {
      opts.json = true;
      continue;
    }
    if (!valueFlags.has(arg)) {
      logStderr(`Unknown argument: ${arg}`);
      usage();
      process.exit(2);
    }
    if (i + 1 >= argv.length) {
      logStderr(`Option ${arg} requires a value.`);
      usage();
      process.exit(2);
    }
    const val = argv[++i];
    switch (arg) {
      case "--cwd":
        opts.cwd = val;
        break;
      case "--mode":
        opts.mode = val.toLowerCase();
        break;
      case "--base":
        opts.base = val;
        break;
      case "--head":
        opts.head = val;
        break;
      case "--commit":
        opts.commit = val;
        break;
      case "--focus":
        opts.focus = val;
        break;
      case "--focus-file":
        opts.focusFile = val;
        break;
      case "--prompt":
        opts.prompt = val;
        break;
      case "--prompt-file":
        opts.promptFile = val;
        break;
      case "--resume":
        opts.resume = val;
        break;
      case "--title":
        opts.title = val;
        break;
      case "--client-name":
        opts.clientName = val;
        break;
      case "--model":
        opts.model = val;
        break;
      case "--effort":
        opts.effort = val.toLowerCase();
        break;
      case "--output-file":
        opts.outputFile = val;
        break;
    }
  }

  if (opts.mode !== "adversarial" && opts.mode !== "native") {
    logStderr(`Invalid --mode "${opts.mode}". Expected "adversarial" or "native".`);
    process.exit(2);
  }
  if (opts.effort && !validEfforts.has(opts.effort)) {
    logStderr(`Invalid --effort "${opts.effort}". Expected one of: none, minimal, low, medium, high, xhigh.`);
    process.exit(2);
  }
  if (opts.focus && opts.focusFile) {
    logStderr("Pass either --focus or --focus-file, not both.");
    process.exit(2);
  }
  if (opts.prompt && opts.promptFile) {
    logStderr("Pass either --prompt or --prompt-file, not both.");
    process.exit(2);
  }
  if (opts.head && !opts.base) {
    logStderr("--head requires --base.");
    process.exit(2);
  }
  const scopeCount = [Boolean(opts.base), Boolean(opts.commit), Boolean(opts.uncommitted)].filter(Boolean).length;
  if (scopeCount > 1) {
    logStderr("Choose at most one of --base, --commit, or --uncommitted.");
    process.exit(2);
  }

  if (opts.focusFile) {
    if (!fs.existsSync(opts.focusFile)) {
      logStderr(`Focus file not found: ${opts.focusFile}`);
      process.exit(2);
    }
    opts.focus = fs.readFileSync(opts.focusFile, "utf8").trim();
  }
  if (opts.promptFile) {
    if (!fs.existsSync(opts.promptFile)) {
      logStderr(`Prompt file not found: ${opts.promptFile}`);
      process.exit(2);
    }
    opts.prompt = fs.readFileSync(opts.promptFile, "utf8").trim();
  }

  if (opts.prompt && (opts.focus || scopeCount > 0 || opts.head)) {
    logStderr("--prompt/--prompt-file cannot be combined with --focus/--focus-file or scope flags (--base, --head, --commit, --uncommitted).");
    process.exit(2);
  }
  if (opts.configuredSandbox && (!opts.prompt || opts.mode === "native")) {
    logStderr("--configured-sandbox requires --prompt or --prompt-file in adversarial mode; reviews stay read-only.");
    process.exit(2);
  }
  if (opts.mode === "native") {
    if (opts.focus) {
      logStderr("Native review mode does not accept --focus/--focus-file; use --mode adversarial (default) or --prompt/--prompt-file.");
      process.exit(2);
    }
    if (opts.head) {
      logStderr("Native review mode does not accept --head because baseBranch reviews against the current checkout; use --mode adversarial.");
      process.exit(2);
    }
    if (opts.effort) {
      logStderr("Native review mode does not accept --effort; use --mode adversarial.");
      process.exit(2);
    }
  }

  return opts;
}

// Programs must not come from the code under review. Bare names are looked up in
// the current directory first on Windows, and npm scripts put the checkout's
// node_modules/.bin on PATH, so judge each candidate by its real location.
const checkouts = new Set();

function excludeCheckout(dir) {
  // Git resolves a relative work tree from its own working directory.
  if (process.env.GIT_WORK_TREE) checkouts.add(canonicalCwd(path.resolve(dir, process.env.GIT_WORK_TREE)));
  for (let current = canonicalCwd(dir); ; current = path.dirname(current)) {
    if (fs.existsSync(path.join(current, ".git"))) {
      checkouts.add(current);
      return;
    }
    if (path.dirname(current) === current) return;
  }
}

function insideCheckout(file) {
  const real = fs.realpathSync.native(file);
  return [...checkouts].some((checkout) => {
    const relative = path.relative(checkout, real);
    return relative !== ".." && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative);
  });
}

function findOnPath(file, requiredBeside = file) {
  const entries = (process.env.PATH ?? "").split(path.delimiter).map((entry) => entry.trim().replace(/^"(.*)"$/, "$1"));
  return entries
    .filter((entry) => path.isAbsolute(entry) && fs.existsSync(path.join(entry, requiredBeside)))
    .map((entry) => path.join(entry, file))
    .find((candidate) => fs.existsSync(candidate) && !insideCheckout(candidate));
}

let gitPath;

function findGit() {
  gitPath ??= findOnPath(process.platform === "win32" ? "git.exe" : "git");
  if (!gitPath) {
    throw new Error("Cannot find git on PATH outside the reviewed checkout.");
  }
  return gitPath;
}

function tryGit(cwd, args) {
  const git = findGit();
  try {
    return execFileSync(git, args, {
      cwd,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"]
    }).trim();
  } catch {
    return null;
  }
}

function gitOrThrow(cwd, args, errorMessage) {
  const out = tryGit(cwd, args);
  if (out === null) {
    throw new Error(errorMessage);
  }
  return out;
}

function canonicalCwd(dir) {
  const resolved = path.resolve(dir);
  try {
    return fs.realpathSync.native(resolved);
  } catch {
    return resolved;
  }
}

function resolveScope(cwd, opts) {
  if (!fs.existsSync(cwd)) {
    throw new Error(`Working directory does not exist: ${cwd}`);
  }
  excludeCheckout(process.cwd());
  excludeCheckout(cwd);
  let gitTop = null;
  if (!(opts.prompt && opts.noGitRoot)) {
    try {
      gitTop = tryGit(cwd, ["rev-parse", "--show-toplevel"]);
    } catch (err) {
      // Only a review of Git changes needs Git.
      if (!opts.prompt) throw err;
    }
  }
  if (gitTop) checkouts.add(canonicalCwd(gitTop));
  const effectiveCwd = !opts.noGitRoot && gitTop ? canonicalCwd(gitTop) : canonicalCwd(cwd);
  const repoName = path.basename(effectiveCwd);

  if (opts.prompt) {
    return {
      cwd: effectiveCwd,
      repoName,
      isGit: Boolean(gitTop),
      scope: "custom",
      base: null,
      baseRef: null,
      head: null,
      commit: null,
      label: "custom prompt",
      checkHeadStable: false
    };
  }

  if (!gitTop) {
    throw new Error(`Not inside a Git repository (${effectiveCwd}). Pass --prompt/--prompt-file for a non-Git review.`);
  }

  const branch = tryGit(effectiveCwd, ["rev-parse", "--abbrev-ref", "HEAD"]) || "HEAD";
  const headSha = gitOrThrow(effectiveCwd, ["rev-parse", "HEAD"], "Cannot resolve HEAD.");

  if (opts.uncommitted) {
    return {
      cwd: effectiveCwd,
      repoName,
      isGit: true,
      scope: "uncommitted",
      base: null,
      baseRef: null,
      head: headSha,
      commit: null,
      label: `${branch} uncommitted`,
      checkHeadStable: false
    };
  }

  if (opts.commit) {
    const commitSha = gitOrThrow(
      effectiveCwd,
      ["rev-parse", "--verify", `${opts.commit}^{commit}`],
      `Cannot resolve commit: ${opts.commit}`
    );
    const parentSha = tryGit(effectiveCwd, ["rev-parse", "--verify", `${commitSha}^`]);
    const shortSha = commitSha.slice(0, 8);
    return {
      cwd: effectiveCwd,
      repoName,
      isGit: true,
      scope: "commit",
      base: parentSha,
      baseRef: parentSha,
      head: commitSha,
      commit: commitSha,
      label: `commit ${shortSha}`,
      checkHeadStable: opts.commit === "HEAD"
    };
  }

  if (opts.base) {
    const upperRef = opts.head || "HEAD";
    const resolvedBase = gitOrThrow(
      effectiveCwd,
      ["rev-parse", "--verify", `${opts.base}^{commit}`],
      `Cannot resolve base ref: ${opts.base}`
    );
    const resolvedHead = gitOrThrow(
      effectiveCwd,
      ["rev-parse", "--verify", `${upperRef}^{commit}`],
      `Cannot resolve head ref: ${upperRef}`
    );
    if (opts.mode !== "native" && resolvedBase === resolvedHead) {
      throw new Error(`Nothing committed between ${opts.base} and ${upperRef}.`);
    }
    const isNativeBaseBranch = opts.mode === "native";
    return {
      cwd: effectiveCwd,
      repoName,
      isGit: true,
      scope: "range",
      base: resolvedBase,
      baseRef: opts.base,
      head: isNativeBaseBranch ? null : resolvedHead,
      commit: null,
      label: isNativeBaseBranch ? `${branch} vs ${opts.base}` : `${branch} ${resolvedBase.slice(0, 7)}..${resolvedHead.slice(0, 7)}`,
      checkHeadStable: !isNativeBaseBranch && upperRef === "HEAD"
    };
  }

  // Auto-detect: prefer uncommitted if dirty, else branch commits vs default branch.
  const status = tryGit(effectiveCwd, ["status", "--porcelain"]);
  if (status) {
    return {
      cwd: effectiveCwd,
      repoName,
      isGit: true,
      scope: "uncommitted",
      base: null,
      baseRef: null,
      head: headSha,
      commit: null,
      label: `${branch} uncommitted`,
      checkHeadStable: false
    };
  }

  const originHead = tryGit(effectiveCwd, ["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"]);
  const defaultRef = originHead || "origin/main";
  const mergeBase = tryGit(effectiveCwd, ["merge-base", defaultRef, "HEAD"]);
  if (mergeBase && mergeBase !== headSha) {
    const isNativeBaseBranch = opts.mode === "native";
    return {
      cwd: effectiveCwd,
      repoName,
      isGit: true,
      scope: "range",
      base: mergeBase,
      baseRef: defaultRef,
      head: isNativeBaseBranch ? null : headSha,
      commit: null,
      label: isNativeBaseBranch ? `${branch} vs ${defaultRef}` : `${branch} ${mergeBase.slice(0, 7)}..${headSha.slice(0, 7)}`,
      checkHeadStable: !isNativeBaseBranch
    };
  }

  // Fallback on default branch with clean tree: review latest commit HEAD.
  const headParent = tryGit(effectiveCwd, ["rev-parse", "--verify", `${headSha}^`]);
  return {
    cwd: effectiveCwd,
    repoName,
    isGit: true,
    scope: "commit",
    base: headParent,
    baseRef: headParent,
    head: headSha,
    commit: headSha,
    label: `commit ${headSha.slice(0, 8)}`,
    checkHeadStable: true
  };
}

function buildAdversarialPrompt(ctx, opts) {
  if (opts.prompt) {
    return opts.prompt;
  }

  let targetBlock;
  if (ctx.scope === "range") {
    targetBlock = [
      `Review committed range: ${ctx.base}..${ctx.head}`,
      `Start by inspecting \`git diff --find-renames --unified=5 ${ctx.base}..${ctx.head}\` and \`git log --oneline ${ctx.base}..${ctx.head}\`.`
    ].join("\n");
  } else if (ctx.scope === "commit") {
    targetBlock = [
      `Review single commit: ${ctx.commit}`,
      `Start by inspecting \`git show --find-renames --unified=5 ${ctx.commit}\`.`
    ].join("\n");
  } else {
    targetBlock = [
      "Review uncommitted working-tree changes (staged, unstaged, and untracked files).",
      "Start by inspecting `git status --short`, `git diff`, and `git diff --cached`."
    ].join("\n");
  }

  const focusSection = opts.focus
    ? `\nContext, intent, and focus:\n${opts.focus}\n`
    : "";

  return `You are performing a rigorous, read-only adversarial code review.

${targetBlock}
${focusSection}
Rules:
- You are strictly read-only. Do not modify files or git state.
- Read surrounding unchanged code as needed to verify assumptions and edge cases, but report only defects introduced or exposed by the reviewed changes.
- Do not nitpick formatting or style unless it causes a real bug, maintenance hazard, or contract violation.
- If there are no defensible defects, say so clearly and concisely.

For each finding, provide:
1. \`file:line\`
2. Severity: \`critical\`, \`high\`, \`medium\`, or \`low\`
3. Confidence: \`0.0\` to \`1.0\`
4. Defect statement (one sentence)
5. Concrete failure scenario
6. Concrete fix recommendation

Start your final answer with exactly one of these lines:
REVIEW OUTCOME: findings
REVIEW OUTCOME: no findings
REVIEW OUTCOME: unable to review

Use the last one when you could not inspect the changes, and say why.

Finish with:
- A brief summary verdict
- One final line: \`ANOTHER ROUND: yes\` or \`ANOTHER ROUND: no\` with a one-sentence reason.`;
}

function buildNativeReviewTarget(ctx, opts) {
  if (opts.prompt) {
    return { type: "custom", instructions: opts.prompt };
  }
  if (ctx.scope === "uncommitted") {
    return { type: "uncommittedChanges" };
  }
  if (ctx.scope === "commit") {
    return { type: "commit", sha: ctx.commit };
  }
  if (ctx.scope === "range") {
    return { type: "baseBranch", branch: ctx.baseRef || ctx.base };
  }
  return { type: "uncommittedChanges" };
}

function resolveCodexSpawnSpec() {
  const override = process.env.CODEX_APP_REVIEW_BIN?.trim();
  if (override) {
    const lower = override.toLowerCase();
    if (lower.endsWith(".mjs") || lower.endsWith(".js") || lower.endsWith(".cjs")) {
      return { command: process.execPath, args: [override, "app-server"], shell: false };
    }
    if (process.platform === "win32" && (lower.endsWith(".cmd") || lower.endsWith(".bat"))) {
      const jsPath = path.join(path.dirname(override), "node_modules", "@openai", "codex", "bin", "codex.js");
      if (fs.existsSync(jsPath)) {
        return { command: process.execPath, args: [jsPath, "app-server"], shell: false };
      }
      return {
        command: process.env.ComSpec || "cmd.exe",
        args: ["/d", "/s", "/c", `""${override}" app-server"`],
        shell: false,
        windowsVerbatimArguments: true,
        killTree: true
      };
    }
    return { command: override, args: ["app-server"], shell: false };
  }

  const missing = "Cannot find codex on PATH outside the reviewed checkout. Install the Codex CLI or set CODEX_APP_REVIEW_BIN.";
  if (process.platform !== "win32") {
    const command = findOnPath("codex");
    if (!command) throw new Error(missing);
    return { command, args: ["app-server"], shell: false };
  }

  // On Windows, prefer invoking the underlying npm JS launcher directly via node
  // so we do not spawn an intermediate cmd.exe wrapper that can orphan children.
  const jsPath = findOnPath(path.join("node_modules", "@openai", "codex", "bin", "codex.js"), "codex.cmd");
  if (jsPath) {
    return { command: process.execPath, args: [jsPath, "app-server"], shell: false };
  }
  const exePath = findOnPath("codex.exe");
  if (exePath) {
    return { command: exePath, args: ["app-server"], shell: false };
  }
  throw new Error(missing);
}

function shorten(text, max = 100) {
  const s = String(text ?? "").replace(/\s+/g, " ").trim();
  return s.length <= max ? s : `${s.slice(0, max - 3)}...`;
}

class AppServerClient {
  constructor(cwd, clientName) {
    this.cwd = cwd;
    this.clientName = clientName;
    this.nextId = 1;
    this.pending = new Map();
    this.notificationHandler = null;
    this.exitListeners = new Set();
    this.stderr = "";
    this.closed = false;
    this.exited = false;
    this.exitError = null;
    this.proc = null;
    this.rl = null;
    this.usedShell = false;
    this.exitPromise = new Promise((resolve) => {
      this.resolveExit = resolve;
    });
  }

  onUnexpectedExit(listener) {
    this.exitListeners.add(listener);
    return () => this.exitListeners.delete(listener);
  }

  async start() {
    const spec = resolveCodexSpawnSpec();
    this.usedShell = Boolean(spec.shell || spec.killTree);
    this.proc = spawn(spec.command, spec.args, {
      cwd: this.cwd,
      env: process.env,
      stdio: ["pipe", "pipe", "pipe"],
      shell: spec.shell,
      windowsVerbatimArguments: Boolean(spec.windowsVerbatimArguments),
      windowsHide: true
    });

    this.proc.stdout.setEncoding("utf8");
    this.proc.stderr.setEncoding("utf8");
    this.proc.stderr.on("data", (chunk) => {
      this.stderr += chunk;
    });

    this.proc.on("error", (err) => {
      this.handleProcessExit(err);
    });

    this.proc.on("exit", (code, signal) => {
      const detail = this.stderr.trim();
      const err =
        !this.closed
          ? new Error(
              `codex app-server exited unexpectedly (${signal ? `signal ${signal}` : `code ${code}`})${detail ? `\n${detail}` : ""}`
            )
          : null;
      this.handleProcessExit(err, code ?? 0);
    });

    this.rl = readline.createInterface({ input: this.proc.stdout });
    this.rl.on("line", (line) => this.handleLine(line));

    await this.request("initialize", {
      clientInfo: {
        name: this.clientName,
        title: "Codex App Review",
        version: VERSION
      },
      capabilities: {
        experimentalApi: false,
        optOutNotificationMethods: [
          "item/agentMessage/delta",
          "item/reasoning/summaryTextDelta",
          "item/reasoning/summaryPartAdded",
          "item/reasoning/textDelta"
        ]
      }
    });
    this.notify("initialized", {});
  }

  handleProcessExit(err, code = 1) {
    if (this.exited) return;
    this.exited = true;
    this.exitError = err;
    const rejectErr = err || new Error("codex app-server closed.");
    for (const p of this.pending.values()) {
      p.reject(rejectErr);
    }
    this.pending.clear();
    if (err) {
      for (const listener of this.exitListeners) {
        listener(err);
      }
    }
    this.resolveExit(code);
  }

  send(payload) {
    if (!this.proc || this.closed || this.exited) {
      throw new Error("codex app-server client is closed.");
    }
    this.proc.stdin.write(`${JSON.stringify(payload)}\n`);
  }

  request(method, params) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject, method });
      try {
        this.send({ id, method, params });
      } catch (err) {
        this.pending.delete(id);
        reject(err);
      }
    });
  }

  notify(method, params = {}) {
    if (!this.closed && !this.exited) {
      this.send({ method, params });
    }
  }

  handleLine(line) {
    if (!line.trim()) return;
    let msg;
    try {
      msg = JSON.parse(line);
    } catch {
      return;
    }

    // Server-initiated request: reject cleanly instead of hanging.
    if (msg.id !== undefined && msg.method) {
      this.send({
        id: msg.id,
        error: { code: -32601, message: `Unsupported server request in read-only review runner: ${msg.method}` }
      });
      return;
    }

    if (msg.id !== undefined) {
      const pending = this.pending.get(msg.id);
      if (!pending) return;
      this.pending.delete(msg.id);
      if (msg.error) {
        const err = new Error(msg.error.message || `RPC ${pending.method} failed`);
        err.rpcCode = msg.error.code;
        err.rpcData = msg.error.data;
        pending.reject(err);
      } else {
        pending.resolve(msg.result ?? {});
      }
      return;
    }

    if (msg.method && this.notificationHandler) {
      this.notificationHandler(msg);
    }
  }

  async close() {
    // Nothing was spawned, so no exit event will ever arrive.
    if (!this.proc) return;
    if (this.closed) {
      await this.exitPromise;
      return;
    }
    this.closed = true;
    try {
      this.rl?.close();
    } catch {}
    try {
      this.proc?.stdin?.end();
    } catch {}

    const killTimer = setTimeout(() => {
      if (this.proc && this.proc.exitCode === null) {
        try {
          if (process.platform === "win32" && this.usedShell && this.proc.pid) {
            execFileSync(path.join(process.env.SystemRoot, "System32", "taskkill.exe"), ["/PID", String(this.proc.pid), "/T", "/F"], { stdio: "ignore" });
          } else {
            this.proc.kill("SIGTERM");
          }
        } catch {}
      }
    }, 3000);
    killTimer.unref();

    await this.exitPromise;
    clearTimeout(killTimer);
  }
}

async function runTurn(client, threadId, startFn) {
  let turnId = null;
  let activeThreadId = threadId;
  const buffered = [];
  let lastAgentMessage = "";
  const finalAnswers = [];
  let reportsPhase = false;
  let reviewText = "";
  const commandsRun = [];
  const errors = [];

  let resolveDone;
  let rejectDone;
  const donePromise = new Promise((resolve, reject) => {
    resolveDone = resolve;
    rejectDone = reject;
  });

  const detachExit = client.onUnexpectedExit((err) => {
    rejectDone(err);
  });

  const handleNotification = (msg) => {
    const params = msg.params ?? {};
    const msgThreadId = params.threadId ?? params.thread?.id ?? null;
    // A resumed thread can still deliver messages from an earlier turn.
    const msgTurnId = params.turnId ?? params.turn?.id ?? null;
    if (msgTurnId && turnId !== "pending" && msgTurnId !== turnId) return;

    switch (msg.method) {
      case "turn/started":
        if (msgThreadId === activeThreadId) {
          logStderr(`Turn started (${params.turn?.id ?? "unknown"}).`);
        }
        break;
      case "item/started": {
        if (msgThreadId && msgThreadId !== activeThreadId) break;
        const item = params.item;
        if (item?.type === "commandExecution" && item.command) {
          logStderr(`Running: ${shorten(item.command, 110)}`);
        } else if (item?.type === "enteredReviewMode") {
          logStderr(`Entered review mode: ${shorten(item.review || "review", 100)}`);
        }
        break;
      }
      case "item/completed": {
        if (msgThreadId && msgThreadId !== activeThreadId) break;
        const item = params.item;
        if (!item) break;
        if (item.type === "commandExecution" && item.command) {
          commandsRun.push(item.command);
        } else if (item.type === "agentMessage" && typeof item.text === "string") {
          lastAgentMessage = item.text;
          if (item.phase) reportsPhase = true;
          if (item.phase === "final_answer") finalAnswers.push(item.text);
        } else if (item.type === "exitedReviewMode" && typeof item.review === "string") {
          reviewText = item.review;
        } else if (item.type === "reasoning" && item.summary) {
          const summaryText = Array.isArray(item.summary)
            ? item.summary.map((s) => (typeof s === "string" ? s : s?.text || "")).filter(Boolean).join(" ")
            : String(item.summary);
          if (summaryText) {
            logStderr(`Reasoning: ${shorten(summaryText, 120)}`);
          }
        }
        break;
      }
      case "error":
        if (msgThreadId && msgThreadId !== activeThreadId) break;
        if (params.willRetry) {
          logStderr(`Transient Codex error (retrying): ${params.error?.message || JSON.stringify(params.error ?? params)}`);
          break;
        }
        errors.push(params.error ?? params);
        logStderr(`Codex error: ${errors.at(-1)?.message || JSON.stringify(errors.at(-1))}`);
        break;
      case "turn/completed":
        if (msgThreadId === activeThreadId || (!msgThreadId && params.turn?.id === turnId)) {
          logStderr(`Turn finished (${params.turn?.status ?? "unknown"}).`);
          resolveDone(params.turn ?? { status: "completed" });
        }
        break;
      default:
        break;
    }
  };

  client.notificationHandler = (msg) => {
    if (!turnId) {
      buffered.push(msg);
      return;
    }
    handleNotification(msg);
  };

  try {
    const response = await startFn();
    if (response?.reviewThreadId) {
      activeThreadId = response.reviewThreadId;
    }
    turnId = response?.turn?.id ?? "pending";

    for (const msg of buffered) {
      handleNotification(msg);
    }
    buffered.length = 0;

    if (response?.turn?.status && response.turn.status !== "inProgress") {
      resolveDone(response.turn);
    }

    const finalTurn = await donePromise.catch((err) => {
      // The server can report the cause and exit before it ends the turn.
      err.causes = errors;
      throw err;
    });
    const status = finalTurn?.status ?? "unknown";
    return {
      threadId: activeThreadId,
      turnId: finalTurn?.id ?? turnId,
      status,
      // A Stop hook can add a closing message after the answer, so keep every
      // final answer. Older servers report no phase; use their last message.
      reviewText: reviewText || finalAnswers.join("\n\n") || (reportsPhase ? "" : lastAgentMessage),
      commandsRun,
      // The terminal error can be generic when an earlier notification was not.
      causes: [finalTurn?.error, ...errors],
      error: status === "completed" ? (finalTurn?.error ?? null) : (finalTurn?.error ?? errors.at(-1) ?? null)
    };
  } finally {
    detachExit();
    client.notificationHandler = null;
  }
}

// One complete, plain-text cause per failed run. Callers decide from this text
// whether to retry, so spell out what a structured error only encodes. Errors
// nest differently in notifications, turns and RPC rejections.
function errorLines(value) {
  if (typeof value === "string") return value.split(/\r?\n/);
  if (!value || typeof value !== "object") return [];
  const info = value.codexErrorInfo;
  const kind = typeof info === "string" ? info : (Object.keys(info ?? {})[0] ?? "");
  const httpStatus = info?.[kind]?.httpStatusCode;
  let hint = "";
  if (kind === "unauthorized") hint = "authentication failed";
  else if (/(Limit|Budget)Exceeded$/.test(kind)) hint = "quota exceeded";
  else if (/^(serverOverloaded|flexUnavailable|policyCapacityUnavailable|internalServerError)$/.test(kind)) hint = "service unavailable";
  else if (httpStatus) hint = `HTTP ${httpStatus}`;
  return [value.message, value.error, value.rpcData, value.additionalDetails, hint].flatMap(errorLines);
}

function describeFailure(errors, fallback) {
  const lines = errors.flatMap(errorLines).map((line) => line.trim()).filter(Boolean);
  return [...new Set(lines)].join("\n") || fallback;
}

// Only the whole first line counts: a later one can be a quotation.
function readOutcome(text) {
  const first = text.trimStart().split(/\r?\n/, 1)[0].replace(/[*_`#]/g, "").trim();
  return /^REVIEW OUTCOME\s*:\s*(findings|no findings|unable to review)\.?$/i.exec(first)?.[1].toLowerCase() ?? null;
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  let client = null;

  const onSignal = async () => {
    logStderr("Interrupted; shutting down codex app-server...");
    if (client) {
      await client.close().catch(() => {});
    }
    process.exit(130);
  };
  process.once("SIGINT", onSignal);
  process.once("SIGTERM", onSignal);

  try {
    const ctx = resolveScope(opts.cwd, opts);
    const sandbox = opts.configuredSandbox ? undefined : "read-only";
    const title = opts.title || `CR: ${ctx.repoName} (${ctx.label})`;

    logStderr(`Starting codex app-server in ${ctx.cwd} (mode=${opts.mode}, scope=${ctx.scope})...`);
    client = new AppServerClient(ctx.cwd, opts.clientName);
    await client.start();

    let threadId;
    if (opts.resume) {
      const resumed = await client.request("thread/resume", {
        threadId: opts.resume,
        cwd: ctx.cwd,
        model: opts.model,
        approvalPolicy: "never",
        sandbox
      });
      threadId = resumed.thread.id;
      logStderr(`Thread resumed: ${threadId} (visible in Codex Desktop)`);
    } else {
      const started = await client.request("thread/start", {
        cwd: ctx.cwd,
        model: opts.model,
        approvalPolicy: "never",
        sandbox,
        serviceName: SERVICE_NAME,
        ephemeral: false
      });
      threadId = started.thread.id;
      try {
        await client.request("thread/name/set", { threadId, name: title });
      } catch (err) {
        logStderr(`Warning: could not set thread title (${err.message})`);
      }
      logStderr(`Thread ready: ${threadId} | title="${title}" (source=vscode, persisted for Codex Desktop)`);
    }

    let result;
    if (opts.mode === "native") {
      const target = buildNativeReviewTarget(ctx, opts);
      result = await runTurn(client, threadId, () =>
        client.request("review/start", {
          threadId,
          delivery: "inline",
          target
        })
      );
    } else {
      const promptText = buildAdversarialPrompt(ctx, opts);
      result = await runTurn(client, threadId, () =>
        client.request("turn/start", {
          threadId,
          input: [{ type: "text", text: promptText, text_elements: [] }],
          model: opts.model,
          effort: opts.effort
        })
      );
    }

    if (ctx.checkHeadStable && ctx.head) {
      const currentHead = tryGit(ctx.cwd, ["rev-parse", "HEAD"]);
      if (currentHead && currentHead !== ctx.head) {
        throw new Error(`HEAD moved during review (${ctx.head} -> ${currentHead}). Discard this review and rerun.`);
      }
    }

    const payload = {
      threadId: result.threadId,
      turnId: result.turnId,
      title: opts.resume ? null : title,
      cwd: ctx.cwd,
      mode: opts.mode,
      scope: ctx.scope,
      base: ctx.base,
      head: ctx.head,
      status: result.status,
      commandsRunCount: result.commandsRun.length,
      error: result.error,
      reviewOutcome: null,
      reviewText: result.reviewText
    };

    if (result.status === "completed" && !result.reviewText.trim()) {
      throw new Error("Codex finished without a final answer.");
    }
    // A refusal is also a completed turn. Do not count it as a review.
    if (result.status === "completed" && opts.mode === "adversarial" && !opts.prompt) {
      const reviewOutcome = readOutcome(result.reviewText);
      if (!reviewOutcome || reviewOutcome === "unable to review") {
        logStderr(`Codex answered: ${shorten(result.reviewText, 400)}`);
        throw new Error(reviewOutcome ? "Codex reported that it could not review the changes." : "Codex did not start its answer with a review outcome.");
      }
      payload.reviewOutcome = reviewOutcome;
    }
    if (opts.outputFile && result.status === "completed") {
      fs.writeFileSync(opts.outputFile, result.reviewText, "utf8");
    }

    if (opts.json) {
      process.stdout.write(`${JSON.stringify(payload, null, 2)}\n`);
    } else {
      process.stdout.write(`# Codex Code Review\n\n`);
      process.stdout.write(`- **Thread ID:** \`${payload.threadId}\` (open in Codex Desktop under \`${ctx.repoName}\`)\n`);
      if (payload.title) {
        process.stdout.write(`- **Title:** ${payload.title}\n`);
      }
      process.stdout.write(`- **Scope:** ${ctx.scope} (${ctx.label})\n`);
      process.stdout.write(`- **Status:** ${payload.status}\n\n`);
      process.stdout.write(`${payload.reviewText || "(No review text returned)"}\n`);
    }

    if (result.status !== "completed") {
      logStderr(`Failed: ${describeFailure(result.causes, `turn ${result.status}`)}`);
    }
    await client.close();
    process.exit(result.status === "completed" ? 0 : 1);
  } catch (err) {
    logStderr(`Failed: ${describeFailure([err, ...(err?.causes ?? [])], "unknown error")}`);
    if (client) {
      await client.close().catch(() => {});
    }
    process.exit(1);
  }
}

main().catch((err) => {
  logStderr(`Failed: ${err instanceof Error ? err.message : String(err)}`);
  process.exit(1);
});
