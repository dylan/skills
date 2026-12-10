-- rex-worker.lua: run Claude Code, Codex or shell workers in hidden Rex terminals,
-- each shown as a status sub-row under the orchestrator's pane.
--
--   rex do rex-worker.lua op=start name=review-api harness=codex brief=brief.md mode=read
--   rex do rex-worker.lua op=wait
--   rex do rex-worker.lua op=resume name=review-api answer="Use option B."
--   rex do rex-worker.lua op=show name=review-api
--   rex do rex-worker.lua op=hide name=review-api
--   rex do rex-worker.lua op=close
--   rex do rex-worker.lua op=list
--
-- Every op prints one JSON object. Arguments can also come from --args @file.json.
-- See SKILL.md next to this file for the full interface.

local TERMINAL = "com.superlogical.terminal"
local SHELL_FLAVOR = "com.superlogical.terminal.shell"
local A = rex.args or {}

---------------------------------------------------------------------------
-- Small helpers

local function fail(msg) error(msg, 0) end

local function str(v)
  if v == nil then return nil end
  return tostring(v)
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function truthy(v) return v == true or v == "true" or v == "1" or v == 1 end

-- "a,b" or {"a","b"} -> {"a","b"}
local function list_arg(v)
  local out = {}
  if v == nil then return out end
  if type(v) == "table" then
    for _, x in ipairs(v) do out[#out + 1] = tostring(x) end
    return out
  end
  for part in tostring(v):gmatch("[^,]+") do
    part = trim(part)
    if part ~= "" then out[#out + 1] = part end
  end
  return out
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function write_file(path, data)
  local tmp = path .. ".tmp"
  local f = assert(io.open(tmp, "wb"))
  f:write(data)
  f:close()
  assert(os.rename(tmp, path))
end

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local function run(argv, opts)
  local r, err = rex.exec(argv, opts)
  if r == nil then fail(argv[1] .. ": " .. tostring(err)) end
  return r
end

local function mkdir(path) run({ "mkdir", "-p", path }) end

local function is_dir(path)
  return run({ "test", "-d", path }).ok
end

local HOME = os.getenv("HOME") or ""
local PWD = os.getenv("PWD") or HOME

-- Make a path absolute against the caller's working directory.
local function abspath(p, base)
  p = tostring(p)
  if p:sub(1, 1) == "/" then return p end
  if p == "~" then return HOME end
  if p:sub(1, 2) == "~/" then return HOME .. p:sub(2) end
  base = base or PWD
  p = p:gsub("^%./", "")
  if p == "." then return base end
  return base .. "/" .. p
end

local function now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

local function uuid()
  local r = rex.exec({ "uuidgen" })
  if r and r.ok then return trim(r.stdout):lower() end
  local s = read_file("/proc/sys/kernel/random/uuid")
  if s then return trim(s):lower() end
  math.randomseed(os.time())
  return (("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"):gsub("[xy]", function(c)
    local v = (c == "x") and math.random(0, 15) or math.random(8, 11)
    return string.format("%x", v)
  end))
end

---------------------------------------------------------------------------
-- JSON output with sorted keys and real empty arrays.

local ARRAY = {}
local function array(t) return setmetatable(t or {}, ARRAY) end

local function is_array(t)
  if getmetatable(t) == ARRAY then return true end
  local n = #t
  if n == 0 then return false end
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return false end
  end
  return true
end

local encode
local function encode_string(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
    return map[c] or string.format("\\u%04x", c:byte())
  end) .. '"'
end

encode = function(v, indent)
  indent = indent or ""
  local t = type(v)
  if v == nil then return "null"
  elseif t == "boolean" then return tostring(v)
  elseif t == "number" then
    if v % 1 == 0 then return string.format("%d", v) end
    return tostring(v)
  elseif t == "string" then return encode_string(v)
  elseif t == "table" then
    local inner = indent .. "  "
    local parts = {}
    if is_array(v) then
      if #v == 0 then return "[]" end
      for _, x in ipairs(v) do parts[#parts + 1] = inner .. encode(x, inner) end
      return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    if #keys == 0 then return "{}" end
    table.sort(keys)
    for _, k in ipairs(keys) do
      parts[#parts + 1] = inner .. encode_string(k) .. ": " .. encode(v[k], inner)
    end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
  end
  return "null"
end

-- Print the result and exit with a status.
local function emit(result, code)
  print(encode(result))
  rex.stop(code or 0)
end

---------------------------------------------------------------------------
-- Session, run directory and registry

-- A worker gets REX_WORKERS_* from its wrapper, so it can start its own
-- workers in the same session, under its own dir, one level deep, and report
-- them on the top orchestrator's pane.
local function env(k) local v = os.getenv(k); if v ~= "" then return v end end
A.session = A.session or env("REX_WORKERS_SESSION")
A.run = A.run or env("REX_WORKERS_RUN")
local DEPTH = tonumber(env("REX_WORKERS_DEPTH")) or 0
-- The orchestrator's pane: its block, the tty its status records go to, and
-- the record id of the worker running this script, if any.
local PANE = env("REX_WORKERS_PANE") or rex.block_id or env("REX_BLOCK")
local PANE_TTY = env("REX_WORKERS_TTY")
local PARENT_ID = env("REX_WORKERS_ID")
local MAX_DEPTH = 2
local SCRIPT = abspath((debug.getinfo(1, "S").source:gsub("^@", "")))

local SID = rex.session_id
if A.session ~= nil then
  local r, err = rex.call("target.resolve", {
    kinds = { "session" }, queries = { str(A.session) },
    context = { session_id = rex.session_id },
  })
  if r == nil then fail("session " .. str(A.session) .. ": " .. tostring(err)) end
  local hit = r.results and r.results[1]
  if not hit or hit.status ~= "resolved" then
    fail("session " .. str(A.session) .. ": " .. (hit and hit.status or "not found"))
  end
  SID = hit.target.session_id
  if SID ~= rex.session_id then
    -- Hear this session's events (child_exited, block_closed) instead of ours.
    local _, aerr = rex.session.attach{ session_id = SID }
    if aerr then fail("attach " .. SID .. ": " .. tostring(aerr)) end
  end
end
if SID == nil then fail("no Rex session: run inside a Rex terminal or pass session=") end

local RUN = A.run and abspath(A.run) or nil
if not RUN then
  local tmp = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
  RUN = tmp .. "/rex-workers/" .. SID:gsub("^session:", "")
end
RUN = RUN:gsub("/+$", "")

local function meta_path(name) return RUN .. "/" .. name .. "/meta.json" end

local function load_meta(name)
  local s = read_file(meta_path(name))
  if not s then return nil end
  local m = rex.json.decode(s)
  return m
end

local function all_metas()
  local out = {}
  if not is_dir(RUN) then return out end
  local r = run({ "ls", "-1", RUN })
  for entry in r.stdout:gmatch("[^\n]+") do
    local m = load_meta(entry)
    if m then out[#out + 1] = m end
  end
  table.sort(out, function(a, b) return (a.started_at or "") < (b.started_at or "") end)
  return out
end

-- Write meta.json, then rebuild workers.json from every meta.json in the run.
-- meta.json files are the source of truth, so parallel starts can't lose a worker.
local function save_meta(m)
  write_file(meta_path(m.name), encode(m) .. "\n")
  local reg = { session_id = SID, run = RUN, updated_at = now(), workers = {} }
  for _, w in ipairs(all_metas()) do
    reg.workers[w.name] = {
      block_id = w.block_id, record_id = w.record_id, harness = w.harness,
      mode = w.mode, cwd = w.cwd, out = w.out,
      harness_session_id = w.harness_session_id, worktree = w.worktree,
      state = w.state, closed = w.closed or false,
    }
  end
  write_file(RUN .. "/workers.json", encode(reg) .. "\n")
end

---------------------------------------------------------------------------
-- Worker state

local FINAL = { done = true, failed = true, question = true }
local CLOSED_NOTE = "terminal closed before the worker exited"

local APP = { codex = "codex", claude = "claude-code", shell = "" }

-- Status records. Programs post Program Status (OSC 7501) records by writing
-- the sequence to their terminal. Workers run in other terminals, so the
-- wrapper and this script write it to the orchestrator pane's tty instead. Each worker owns one child record,
-- id=<name> (or <parent>/<name> for a nested worker), which Rex shows as a
-- sub-row under the pane in the tab popover. Rex keeps working and blocked
-- records until the pane's foreground process exits, and done and error
-- until they are cleared.
local STATUS_SH = [=[
b64() { printf '%s' "$1" | tr -d '\000-\037\177' | cut -c1-200 | base64 | tr -d '\n'; }
st() { # st STATE MSG [EXTRA]; uses $tty $id $app
  [ -n "$tty" ] || return 0
  if [ "$1" = clear ]; then r="id=$id:state=clear"
  else r="id=$id:state=$1${3:-}${app:+:app=$app}:title=$(b64 "${id##*/}"):msg=$(b64 "$2")"; fi
  { printf '\033]7501;%s\033\\' "$r" >"$tty"; } 2>/dev/null || true
}
]=]

local function post(m, state, msg, extra)
  if not m.tty or not m.record_id then return end
  rex.exec({ "sh", "-c", STATUS_SH .. 'tty=$1 id=$2 app=$3; st "$4" "$5" "$6"', "rex-worker",
    m.tty, m.record_id, APP[m.harness] or "", state, msg or "", extra or "" })
end

-- The tty of the pane the orchestrator runs in, such as /dev/ttys000.
local function pane_tty()
  if PANE_TTY then return PANE_TTY end
  if not PANE then return nil end
  local p = rex.block.call(TERMINAL, "process", { session_id = rex.session_id, block_id = PANE })
  local proc = p and (p.foreground or p.child)
  if not proc or not proc.pid then return nil end
  local r = rex.exec({ "ps", "-o", "tty=", "-p", tostring(proc.pid) })
  local t = r and r.ok and trim(r.stdout) or ""
  if t == "" or t:match("^%?") then return nil end
  if t:sub(1, 1) ~= "/" then t = "/dev/" .. t end
  return t
end

-- The terminal's process info, or nil when the block no longer exists.
local function probe(m)
  if not m.block_id then return nil end
  local r = rex.block.call(TERMINAL, "process", { session_id = SID, block_id = m.block_id })
  return r
end

-- QUESTION: protocol. Returns the question text when the final message
-- starts with QUESTION: (markdown emphasis or heading marks allowed).
local function parse_question(text)
  if not text then return nil end
  local body = text:gsub("^%s+", "")
  local stripped = body:gsub("^[%*_#>%s]*", "")
  if stripped:sub(1, 9) ~= "QUESTION:" then return nil end
  local q = stripped:sub(10):gsub("^[%*_%s]*", "")
  return trim(q)
end

local function codex_session_id(m)
  local log = m.log and read_file(m.log)
  if not log then return nil end
  return log:match("session id: ([%x%-]+)")
end

-- Record how a worker ended. exit_code may be nil when it is unknown.
local function finalize(m, exit_code, note)
  if exit_code == nil then
    local s = read_file(m.dir .. "/exit_code")
    exit_code = s and tonumber(trim(s)) or nil
  end
  m.exit_code = exit_code
  m.finished_at = now()
  m.question = nil
  m.note = note
  if m.harness == "codex" and not m.harness_session_id then
    m.harness_session_id = codex_session_id(m)
  end
  if exit_code == 0 then
    local q = parse_question(read_file(m.out))
    if q then m.state = "question"; m.question = q else m.state = "done" end
  else
    m.state = "failed"
  end
  -- The wrapper reports its own ending; a terminal closed under it can't.
  if note == CLOSED_NOTE then post(m, "error", "closed before it finished") end
  save_meta(m)
  return m
end

-- Bring a worker's recorded state up to date with its block.
local function refresh(m)
  if m.closed or FINAL[m.state] then return m end
  local p = probe(m)
  if p == nil then
    m.closed = true
    return finalize(m, nil, CLOSED_NOTE)
  end
  if p.last_exit then return finalize(m, p.last_exit.exit_code) end
  if m.harness == "codex" and not m.harness_session_id then
    m.harness_session_id = codex_session_id(m)
    if m.harness_session_id then save_meta(m) end
  end
  return m
end

local function report(m)
  local r = {
    name = m.name, state = m.state, exit_code = m.exit_code, out = m.out,
    harness = m.harness, block_id = m.block_id,
  }
  if m.state == "question" then r.question = m.question end
  if m.note then r.note = m.note end
  return r
end

---------------------------------------------------------------------------
-- Launching a worker terminal

-- Wrapper run by sh in the worker's hidden terminal. Every value arrives as a
-- positional argument; nothing is interpolated into the script.
--
-- It reports the worker's status record on the orchestrator's pane (see
-- STATUS_SH): `working` while the harness runs, then `done`, `error`, or
-- `blocked:kind=question`. The record belongs to the pane, so it outlives
-- this wrapper, and the wrapper exits as soon as the harness does.
local WRAPPER = STATUS_SH .. [=[
dir=$1 in=$2 tee=$3 merge=$4 out=$5 app=$6 id=$7 tty=$8 task=$9
shift 9
st working "$task"
rm -f "$dir/exit_code"
if [ "$merge" = 1 ]; then
  { "$@" <"$in" 2>&1; echo $? >"$dir/exit_code"; } | tee "$tee"
else
  { "$@" <"$in"; echo $? >"$dir/exit_code"; } | tee "$tee"
fi
rc=$(cat "$dir/exit_code" 2>/dev/null)
rc=${rc:-1}
first=$(sed -n '/[^[:space:]]/{p;q;}' "$out" 2>/dev/null | sed 's/^[*_#> ]*//')
case "$rc:$first" in
  0:QUESTION:*) s=question
    st blocked "$(printf '%s' "$first" | sed 's/^QUESTION:[[:space:]]*//')" ":kind=question" ;;
  0:*) s=done; st done "done" ;;
  *) s=failed; st error "exit $rc" ;;
esac
printf '\n[rex-worker] %s: %s (exit %s)\n' "$id" "$s" "$rc"
exit "$rc"
]=]


-- Claude Code renames the whole Rex session after its own session title when
-- it sees these variables, so agent harnesses run without them.
local NO_REX_ENV = { "env", "-u", "REX_BLOCK", "-u", "REX_SERVER", "-u", "REX_BIN_DIR" }

-- First non-blank line of a file, single line, for the record's msg.
local function first_line(path)
  local s = read_file(path) or ""
  local line = s:match("[^\n]*%S[^\n]*") or ""
  line = trim(line:gsub("^[%*_#>%s]*", ""))
  return line
end

local CLAUDE_PERMS = {
  -- Read mode: no edit tools, and anything that would prompt is denied.
  read = { "--permission-mode", "dontAsk", "--permission-prompts", "none",
           "--disallowed-tools", "Edit,Write,NotebookEdit" },
  -- Write mode: auto mode approves edits and commands; prompts are denied, never waited on.
  write = { "--permission-mode", "auto", "--permission-prompts", "none" },
}

local function append(t, ...)
  for _, x in ipairs({ ... }) do t[#t + 1] = x end
  return t
end

-- Build the harness command, its stdin file, the file its output is tee'd to,
-- and whether stderr is merged into that file.
-- turn: 1 for start; resume passes the answer file.
local function build(m, answer_file)
  local cmd, stdin, tee, merge = {}, nil, m.out, "0"
  if m.harness ~= "shell" then append(cmd, unpack(NO_REX_ENV)) else append(cmd, "env") end
  append(cmd, "REX_WORKERS_SESSION=" .. SID, "REX_WORKERS_RUN=" .. m.dir .. "/run",
    "REX_WORKERS_DEPTH=" .. (DEPTH + 1), "REX_WORKERS_SCRIPT=" .. SCRIPT,
    "REX_WORKERS_ID=" .. m.record_id)
  if m.tty then append(cmd, "REX_WORKERS_TTY=" .. m.tty) end
  if m.pane then append(cmd, "REX_WORKERS_PANE=" .. m.pane) end
  if m.harness == "codex" then
    tee, merge = m.log, "1"
    if answer_file then
      append(cmd, "codex", "exec", "resume", "--skip-git-repo-check", "-o", m.out,
        "-c", 'sandbox_mode="' .. m.sandbox .. '"')
    else
      append(cmd, "codex", "exec")
      for _, img in ipairs(m.images or {}) do append(cmd, "-i", img) end
      append(cmd, "-s", m.sandbox, "--skip-git-repo-check", "-C", m.cwd, "-o", m.out)
    end
    if m.model then append(cmd, "-m", m.model) end
    if m.effort then append(cmd, "-c", "model_reasoning_effort=" .. m.effort) end
    if answer_file then append(cmd, m.harness_session_id) end
    append(cmd, "-")
    stdin = answer_file or m.brief
  elseif m.harness == "claude" then
    append(cmd, "claude", "-p")
    if answer_file then append(cmd, "--resume", m.harness_session_id)
    else append(cmd, "--session-id", m.harness_session_id) end
    append(cmd, unpack(CLAUDE_PERMS[m.mode]))
    if m.model then append(cmd, "--model", m.model) end
    if m.effort then append(cmd, "--effort", m.effort) end
    stdin = answer_file or m.brief
  else
    -- shell: the brief is the script; on resume it gets the answer file as $1.
    append(cmd, "sh", m.brief)
    if answer_file then append(cmd, answer_file) end
    stdin = "/dev/null"
  end
  return cmd, stdin, tee, merge
end

-- Hidden terminals start at 80x24; give headless harnesses room to print.
local COLUMNS, ROWS = 160, 50

local function launch(m, answer_file)
  local cmd, stdin, tee, merge = build(m, answer_file)
  local task = first_line(stdin)
  if task == "" then task = m.name end
  local argv = { "sh", "-c", WRAPPER, "rex-worker", m.dir, stdin, tee, merge, m.out,
                 APP[m.harness], m.record_id, m.tty or "", task }
  for _, x in ipairs(cmd) do argv[#argv + 1] = x end
  -- A detached block runs in no window until op=show places it.
  local r, err = rex.call("session.new_block", {
    session_id = SID,
    flavor = SHELL_FLAVOR,
    label = m.name,
    options = { command = argv, cwd = m.cwd, exit = { on_completion = false } },
  })
  if r == nil or not r.block_id then fail("new_block: " .. tostring(err)) end
  m.block_id = r.block_id
  rex.block.call(TERMINAL, "resize", { session_id = SID, block_id = m.block_id, columns = COLUMNS, rows = ROWS })
  m.command = cmd
  m.state = "running"
  m.exit_code = nil
  m.question = nil
  m.note = nil
  m.collected = false
  m.closed = false
  m.started_at = now()
  m.finished_at = nil
end

---------------------------------------------------------------------------
-- Ops

local ops = {}

-- Close a worker's block, first closing every open worker it started
-- (its nested run), as op=close all=true force=true would.
-- Adds { name, state [, parent] } entries to closed.
local close_worker
local function close_nested(m, closed)
  local nested = m.dir .. "/run"
  if not is_dir(nested) then return end
  local saved = RUN
  RUN = nested
  for _, c in ipairs(all_metas()) do
    if not c.closed then c = refresh(c) end
    if not c.closed then close_worker(c, closed, m.name) end
  end
  RUN = saved
end

close_worker = function(m, closed, parent)
  close_nested(m, closed)
  rex.call("block.close", { session_id = SID, block_id = m.block_id })
  post(m, "clear")
  if m.state == "running" then
    m.state = "failed"
    m.note = "closed while running (force=true)"
    m.finished_at = now()
  end
  m.closed = true
  save_meta(m)
  closed[#closed + 1] = { name = m.name, state = m.state, parent = parent }
end

function ops.start()
  if DEPTH >= MAX_DEPTH then
    fail("workers at this level can't start workers (depth " .. DEPTH .. "; limit " .. MAX_DEPTH .. ")")
  end
  local name = str(A.name) or fail("start needs name=")
  if not name:match("^[a-z0-9][a-z0-9-]*$") then fail("name must be kebab-case: " .. name) end
  if #name > 32 then fail("name must be 32 characters or fewer: " .. name) end
  local harness = str(A.harness) or fail("start needs harness=claude|codex|shell")
  if not APP[harness] then fail("harness must be claude, codex or shell") end
  local mode = str(A.mode) or "read"
  if mode ~= "read" and mode ~= "write" then fail("mode must be read or write") end
  local brief = abspath(str(A.brief) or fail("start needs brief="))
  local brief_text = read_file(brief) or fail("can't read brief " .. brief)
  local cwd = abspath(str(A.cwd) or PWD)
  if not is_dir(cwd) then fail("cwd is not a directory: " .. cwd) end
  local images = {}
  for _, img in ipairs(list_arg(A.images)) do
    if harness ~= "codex" then fail("images= works with harness=codex only") end
    local p = abspath(img)
    if not exists(p) then fail("image not found: " .. p) end
    images[#images + 1] = p
  end

  -- Refuse a name a live worker or another block in the session already uses.
  local old = load_meta(name)
  if old and not old.closed and probe(old) ~= nil then
    fail("worker " .. name .. " is still open; close it first or pick another name")
  end
  local blocks = rex.call("session.list_blocks", { session_id = SID })
  for _, b in ipairs((blocks and blocks.blocks) or {}) do
    if b.label == name then fail("a block labeled " .. name .. " already exists in this session") end
  end

  -- Optional git worktree, a sibling of the repository's top level.
  local worktree
  if truthy(A.worktree) then
    local top = run({ "git", "-C", cwd, "rev-parse", "--show-toplevel" })
    if not top.ok then fail("worktree=true but " .. cwd .. " is not in a git repository") end
    top = trim(top.stdout)
    local prefix = trim(run({ "git", "-C", cwd, "rev-parse", "--show-prefix" }).stdout)
    local path = top .. "-" .. name
    if is_dir(path) then fail("worktree path already exists: " .. path) end
    local branch = str(A.branch) or ("rex-workers/" .. name)
    local argv = { "git", "-C", cwd, "worktree", "add", path, "-b", branch }
    if A.base then argv[#argv + 1] = str(A.base) end
    local r = run(argv)
    if not r.ok then fail("git worktree add failed: " .. trim(r.stderr)) end
    worktree = { path = path, branch = branch, base = str(A.base), repo = top }
    cwd = (prefix ~= "") and (path .. "/" .. prefix:gsub("/$", "")) or path
  end

  local dir = RUN .. "/" .. name
  mkdir(dir)
  for _, f in ipairs({ "out.md", "log.txt", "exit_code" }) do os.remove(dir .. "/" .. f) end
  local ext = brief:match("%.[%w]+$") or ".md"
  local brief_copy = dir .. "/brief" .. ext
  write_file(brief_copy, brief_text)

  local m = {
    name = name, harness = harness, mode = mode, cwd = cwd, dir = dir,
    brief = brief_copy, brief_source = brief, out = dir .. "/out.md",
    log = (harness == "codex") and (dir .. "/log.txt") or nil,
    model = str(A.model), effort = str(A.effort),
    images = (#images > 0) and images or nil,
    sandbox = (mode == "write") and "workspace-write" or "read-only",
    worktree = worktree, session_id = SID, turn = 1,
    record_id = PARENT_ID and (PARENT_ID .. "/" .. name) or name,
    tty = pane_tty(), pane = PANE,
  }
  if harness ~= "codex" then m.sandbox = nil end
  if harness == "claude" then m.harness_session_id = uuid() end
  launch(m)
  save_meta(m)

  emit({
    name = name, block_id = m.block_id, record_id = m.record_id, tty = m.tty, harness = harness,
    mode = mode, cwd = cwd, out = m.out, dir = dir, run = RUN,
    harness_session_id = m.harness_session_id, worktree = worktree,
  })
end

function ops.wait()
  local names = list_arg(A.names or A.name)
  local timeout = tonumber(A.timeout or 540) or fail("timeout must be a number of seconds")
  local targets = {}
  if #names > 0 then
    for _, n in ipairs(names) do targets[#targets + 1] = load_meta(n) or fail("no worker named " .. n) end
  else
    for _, m in ipairs(all_metas()) do
      if not m.collected and not m.closed then targets[#targets + 1] = m end
    end
  end

  local pending, count = {}, 0
  local results = {}

  local function finish(timed_out)
    local out, code = array(), 0
    local rank = { done = 0, timeout = 1, question = 2, failed = 3 }
    local worst = "done"
    for _, m in ipairs(targets) do
      local r
      if pending[m.block_id] then
        r = report(m)
        r.state = "timeout"
      else
        r = results[m.name] or report(m)
        m.collected = true
        save_meta(m)
      end
      if rank[r.state] > rank[worst] then worst = r.state end
      out[#out + 1] = r
    end
    code = ({ done = 0, failed = 3, question = 4, timeout = 5 })[worst]
    emit({ run = RUN, workers = out }, code)
  end

  local function settle(m, exit_code, note)
    if not pending[m.block_id] then return end
    pending[m.block_id] = nil
    count = count - 1
    finalize(m, exit_code, note)
    results[m.name] = report(m)
    if count == 0 then finish(false) end
  end

  -- Handlers first, so an exit that lands during the checks below is still heard.
  rex.on("terminal.child_exited", function(ctx, ev)
    local id = ev.block_id or ctx.block_id
    local m = id and pending[id]
    if m then settle(m, ev.exit_code) end
  end)
  rex.on("block_closed", function(ctx, ev)
    local m = ev.block_id and pending[ev.block_id]
    if m then
      m.closed = true
      settle(m, nil, CLOSED_NOTE)
    end
  end)

  -- Catch workers that already exited (the race) or whose terminal is gone.
  for _, m in ipairs(targets) do
    if not m.closed and not FINAL[m.state] then
      local p = probe(m)
      if p == nil then
        m.closed = true
        finalize(m, nil, CLOSED_NOTE)
      elseif p.last_exit then
        finalize(m, p.last_exit.exit_code)
      else
        pending[m.block_id] = m
        count = count + 1
      end
    end
    if not pending[m.block_id] then results[m.name] = report(m) end
  end

  if count == 0 then finish(false) end
  if timeout > 0 then rex.after(timeout, function() finish(true) end) end
end

function ops.resume()
  local name = str(A.name) or fail("resume needs name=")
  local m = load_meta(name) or fail("no worker named " .. name)
  local answer = str(A.answer)
  if A.answer_file then
    answer = read_file(abspath(str(A.answer_file))) or fail("can't read " .. str(A.answer_file))
  end
  if not answer or trim(answer) == "" then fail("resume needs answer= or answer_file=") end

  m = refresh(m)
  if m.state == "running" then fail("worker " .. name .. " is still running") end
  if m.harness ~= "shell" and not m.harness_session_id then
    fail("no " .. m.harness .. " session id recorded for " .. name .. "; can't resume")
  end

  -- Close the old terminal, keep the previous output as out.<turn>.md.
  local closed = array()
  if not m.closed then
    close_nested(m, closed)
    rex.call("block.close", { session_id = SID, block_id = m.block_id })
    m.closed = true
  end
  local turn = m.turn or 1
  if exists(m.out) then os.rename(m.out, m.dir .. "/out." .. turn .. ".md") end
  if m.log and exists(m.log) then os.rename(m.log, m.dir .. "/log." .. turn .. ".txt") end
  m.turn = turn + 1
  local answer_file = m.dir .. "/answer." .. m.turn .. ".md"
  write_file(answer_file, answer)

  launch(m, answer_file)
  save_meta(m)
  emit({
    name = name, block_id = m.block_id, record_id = m.record_id, harness = m.harness,
    out = m.out, turn = m.turn, previous_out = m.dir .. "/out." .. turn .. ".md",
    harness_session_id = m.harness_session_id, closed = (#closed > 0) and closed or nil,
  })
end

function ops.close()
  local names = list_arg(A.names or A.name)
  local all, force = truthy(A.all), truthy(A.force)
  local named = {}
  for _, n in ipairs(names) do named[n] = true end

  local closed, kept = array(), array()
  local targets = {}
  if #names > 0 then
    for _, n in ipairs(names) do targets[#targets + 1] = load_meta(n) or fail("no worker named " .. n) end
  else
    targets = all_metas()
  end

  for _, m in ipairs(targets) do
    if not m.closed then
      m = refresh(m)
    end
    if m.closed then
      post(m, "clear")
      if named[m.name] then kept[#kept + 1] = { name = m.name, state = m.state, reason = "already closed" } end
    elseif m.state == "running" and not force then
      kept[#kept + 1] = { name = m.name, state = m.state, reason = "running; pass force=true to close it" }
    elseif m.state == "failed" and not named[m.name] and not all then
      kept[#kept + 1] = { name = m.name, state = m.state, reason = "failed; left open to read. Name it or pass all=true" }
    else
      close_worker(m, closed)
    end
  end
  emit({ run = RUN, closed = closed, kept = kept })
end

-- Show a worker's terminal as a split below the orchestrator's pane, or
-- below anchor=, without closing it; hide detaches it again.
local function worker_arg(op)
  local name = str(A.name) or fail(op .. " needs name=")
  local m = refresh(load_meta(name) or fail("no worker named " .. name))
  if m.closed then fail("worker " .. name .. "'s terminal is closed") end
  return m
end

function ops.show()
  local m = worker_arg("show")
  local anchor = str(A.anchor) or m.pane or PANE
  if not anchor then fail("show needs anchor= outside a Rex terminal") end
  if not anchor:match("^block:") then
    local r = rex.call("target.resolve", { kinds = { "block" }, queries = { anchor },
      context = { session_id = SID } })
    local hit = r and r.results and r.results[1]
    if not hit or hit.status ~= "resolved" then fail("anchor " .. anchor .. ": not found") end
    anchor = hit.target.block_id
  end
  local _, err = rex.call("session.move_block", {
    session_id = SID, block_id = m.block_id, anchor_block_id = anchor,
    direction = "vertical", side = "after", ratio = 0.6,
  })
  if err then fail("move_block: " .. tostring(err) .. " (pass anchor= with a block in the worker's session)") end
  emit({ name = m.name, block_id = m.block_id, shown = true, anchor = anchor })
end

function ops.hide()
  local m = worker_arg("hide")
  local _, err = rex.call("session.detach_block", { session_id = SID, block_id = m.block_id })
  if err then fail("detach_block: " .. tostring(err)) end
  emit({ name = m.name, block_id = m.block_id, shown = false })
end

function ops.list()
  local out = array()
  local placement = {}
  local blocks = rex.call("session.list_blocks", { session_id = SID })
  for _, b in ipairs((blocks and blocks.blocks) or {}) do placement[b.block_id] = b.placement end
  for _, m in ipairs(all_metas()) do
    m = refresh(m)
    out[#out + 1] = {
      name = m.name, state = m.state, harness = m.harness, mode = m.mode,
      block_id = m.block_id, record_id = m.record_id, open = not m.closed,
      shown = (not m.closed and placement[m.block_id] == "placed") or false,
      cwd = m.cwd, out = m.out, exit_code = m.exit_code, question = m.question,
      harness_session_id = m.harness_session_id, worktree = m.worktree,
      collected = m.collected or false, turn = m.turn, note = m.note,
    }
  end
  emit({ run = RUN, session_id = SID, workers = out })
end

local op = str(A.op) or fail("pass op=start|wait|resume|show|hide|close|list")
local fn = ops[op] or fail("unknown op " .. op .. "; use start, wait, resume, show, hide, close or list")
fn()
