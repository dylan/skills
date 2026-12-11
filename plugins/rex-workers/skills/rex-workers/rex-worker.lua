-- rex-worker.lua: run coding agents as interactive workers in Rex terminals,
-- hidden and shown as status rows under the orchestrator's pane
-- (placement=rows), each in its own background tab (placement=windows), or each
-- in a minimized floating pane over the orchestrator's window (placement=floating).
--
--   rex do rex-worker.lua op=start name=review-api cmd='codex "$(cat "$REX_WORKER_BRIEF")"' brief_file=brief.md
--   rex do rex-worker.lua op=start name=review-api placement=windows window_close=manual cmd=... brief_file=brief.md
--   rex do rex-worker.lua op=wait
--   rex do rex-worker.lua op=reply name=review-api text="Use option B."
--   rex do rex-worker.lua op=reply name=review-api keys=down,enter
--   rex do rex-worker.lua op=show name=review-api
--   rex do rex-worker.lua op=hide name=review-api
--   rex do rex-worker.lua op=close
--   rex do rex-worker.lua op=list
--
-- Workers report their own state with Program Status (OSC 7501) records on
-- their terminals. The script knows nothing about any agent: it follows those
-- records through Rex events, mirrors them as rows on the orchestrator's pane
-- in rows placement, and types into the worker's terminal when the
-- orchestrator replies. In windows and floating placement the worker's tab or
-- pane shows its own record, so the script mirrors nothing.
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

-- A worker gets REX_WORKERS_* in its environment, so it can start its own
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
-- Where workers run, and whether close closes a worker's tab or floating
-- pane; nested workers
-- inherit both from their parent unless told otherwise.
local PLACEMENT = env("REX_WORKERS_PLACEMENT") or "floating"
local WINDOW_CLOSE = env("REX_WORKERS_WINDOW_CLOSE") or "auto"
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
    -- Hear this session's events instead of ours.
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
  return rex.json.decode(s)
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

local function save_meta(m)
  write_file(meta_path(m.name), encode(m) .. "\n")
end

---------------------------------------------------------------------------
-- Status rows on the orchestrator's pane
--
-- Programs post Program Status (OSC 7501) records by writing the sequence to
-- their terminal. The orchestrator's pane is a different terminal from the
-- worker's, so the script writes to the pane's tty. Each worker owns one
-- child record, id=<name> (or <parent>/<name> for a nested worker), which Rex
-- shows as a row under the pane. The pane's own record, which has no id, is
-- never touched.
local STATUS_SH = [=[
b64() { printf '%s' "$1" | tr -d '\000-\037\177' | cut -c1-200 | base64 | tr -d '\n'; }
st() { # st STATE KIND MSG; uses $tty $id $app
  [ -n "$tty" ] || return 0
  if [ "$1" = clear ]; then r="id=$id:state=clear"
  else r="id=$id:state=$1${2:+:kind=$2}${app:+:app=$app}:title=$(b64 "${id##*/}"):msg=$(b64 "$3")"; fi
  { printf '\033]7501;%s\033\\' "$r" >"$tty"; } 2>/dev/null || true
}
]=]

local function post(m, state, kind, msg, app)
  if not m.tty or not m.record_id then return end
  if app and not app:match("^[A-Za-z0-9_.+-]+$") then app = nil end
  rex.exec({ "sh", "-c", STATUS_SH .. 'tty=$1 id=$2 app=$3; st "$4" "$5" "$6"', "rex-worker",
    m.tty, m.record_id, app or "", state, kind or "", msg or "" })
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

---------------------------------------------------------------------------
-- Reading a worker's terminal

local function tcall(m, method, args)
  args = args or {}
  args.session_id = SID
  args.block_id = m.block_id
  return rex.block.call(TERMINAL, method, args)
end

-- The record that speaks for the worker, or nil. Agents report on their own
-- terminal: mostly the root record (no id), sometimes child records too, as
-- Codex does for its startup prompts (id=startup/trust). A blocked record
-- wins, since it means the worker waits on someone; then the root record;
-- then the newest child.
local function worker_record(m)
  local r = tcall(m, "program_status")
  local root, blocked, newest
  for _, rec in ipairs((r and r.records) or {}) do
    if rec.state == "blocked" and not blocked then blocked = rec end
    if rec.id == nil or rec.id == "" then root = rec
    elseif not newest or (rec.updated_at or "") > (newest.updated_at or "") then newest = rec end
  end
  local rec = blocked or root or newest
  if rec and (rec.msg == nil or rec.msg == "") and rec.id and rec.id ~= "" then
    rec.msg = rec.id
  end
  return rec
end

-- The terminal's process info, or nil when the block no longer exists.
local function probe(m)
  if not m.block_id then return nil end
  return tcall(m, "process")
end

-- The last n non-empty lines of the worker's screen.
local function screen(m, n)
  local r = tcall(m, "format", { area = { from = { tag = "active", x = 0, y = 0 } } })
  local text = r and r.content
  if not text then return nil end
  local lines = {}
  for line in text:gmatch("[^\n]+") do
    line = line:gsub("%s+$", "")
    if line:match("%S") then lines[#lines + 1] = line end
  end
  local first = math.max(1, #lines - (n or 40) + 1)
  return table.concat(lines, "\n", first)
end

-- Where a worker stands now, from its terminal alone:
--   { state, kind, msg, app, updated_at, exit_code, open }
-- state is the worker's own record state, or "starting" before its first
-- report, "exited" when its program ended without leaving done or error, and
-- "closed" when its terminal is gone.
local function status(m)
  if m.closed then return { state = "closed", open = false } end
  local p = probe(m)
  if p == nil then return { state = "closed", open = false } end
  local rec = worker_record(m)
  local s = { open = true }
  if p.last_exit then s.exit_code = p.last_exit.exit_code end
  if rec then
    s.state, s.kind, s.msg, s.updated_at, s.record = rec.state, rec.kind, rec.msg, rec.updated_at, rec.id
    s.app = rec.effective_app or rec.app
  end
  if s.exit_code ~= nil and s.state ~= "done" and s.state ~= "error" then
    s.state = "exited"
  elseif not s.state then
    s.state = "starting"
  end
  return s
end

-- A signature of the status, so wait reports each change once.
local function signature(s)
  return table.concat({ s.state or "", s.kind or "", s.record or "", s.updated_at or "",
    tostring(s.exit_code or "") }, "|")
end

---------------------------------------------------------------------------
-- Ops

local ops = {}

local function block_args(options, label)
  return { session_id = SID, flavor = SHELL_FLAVOR, label = label, options = options }
end

local function rex_bin()
  local dir = env("REX_BIN_DIR")
  if dir and exists(dir .. "/rex") then return dir .. "/rex" end
  return "rex"
end

-- The window that holds a block, and the floating layer it's in, or nil when
-- the block isn't placed in this session.
local function locate(block_id)
  if not block_id then return nil end
  local v = rex.call("session.view", { session_id = SID })
  for _, w in ipairs((v and v.windows) or {}) do
    for _, l in ipairs(w.layers or {}) do
      for _, b in ipairs(l.blocks or {}) do
        if b.block_id == block_id then return w.window_id, l end
      end
    end
  end
  return nil
end

local function window_of(block_id) return (locate(block_id)) end

-- Hidden terminals start at 80x24; give agents' full-screen interfaces room.
local SIZE = { columns = 160, rows = 50 }

-- Close a worker: first every open worker it started (its nested run), then
-- its watcher, then its terminal, and remove its row.
local close_worker
local function close_nested(m, closed)
  local nested = m.dir .. "/run"
  if not is_dir(nested) then return end
  local saved = RUN
  RUN = nested
  for _, c in ipairs(all_metas()) do
    if not c.closed then close_worker(c, closed, m.name) end
  end
  RUN = saved
end

-- A windows or floating worker under window_close=manual keeps its tab or
-- pane: the script stops tracking it, and the user reads it and closes it by hand.
local function keeps_tab(m) return m.window_close == "manual" and m.placement ~= "rows" end

close_worker = function(m, closed, parent)
  close_nested(m, closed)
  local s = status(m)
  if m.watch_block_id then rex.call("block.close", { session_id = SID, block_id = m.watch_block_id }) end
  local left_open = keeps_tab(m) and s.open or nil
  -- Closing the only block of a tab or floating layer closes it too, and
  -- closing the block alone spares anything the user moved in beside it.
  if not left_open and m.block_id then
    rex.call("block.close", { session_id = SID, block_id = m.block_id })
  end
  post(m, "clear")
  m.closed = true
  m.closed_at = now()
  m.left_open = left_open
  save_meta(m)
  closed[#closed + 1] = { name = m.name, state = s.state, parent = parent, left_open = left_open }
end

function ops.start()
  if DEPTH >= MAX_DEPTH then
    fail("workers at this level can't start workers (depth " .. DEPTH .. "; limit " .. MAX_DEPTH .. ")")
  end
  local name = str(A.name) or fail("start needs name=")
  if not name:match("^[a-z0-9][a-z0-9-]*$") then fail("name must be kebab-case: " .. name) end
  if #name > 32 then fail("name must be 32 characters or fewer: " .. name) end
  local cmd = str(A.cmd) or fail("start needs cmd=, the command line that starts the agent")
  if trim(cmd) == "" then fail("cmd is empty") end
  local brief_text = str(A.brief)
  if A.brief_file then
    local p = abspath(str(A.brief_file))
    brief_text = read_file(p) or fail("can't read brief_file " .. p)
  end
  local cwd = abspath(str(A.cwd) or PWD)
  if not is_dir(cwd) then fail("cwd is not a directory: " .. cwd) end
  local placement = str(A.placement) or PLACEMENT
  if placement ~= "rows" and placement ~= "windows" and placement ~= "floating" then
    fail("placement must be rows, windows or floating: " .. placement)
  end
  local window_close = str(A.window_close) or WINDOW_CLOSE
  if window_close ~= "auto" and window_close ~= "manual" then
    fail("window_close must be auto or manual: " .. window_close)
  end

  -- Refuse a name an open worker or another block in the session already uses.
  local old = load_meta(name)
  if old and not old.closed and probe(old) ~= nil then
    fail("worker " .. name .. " is still open; close it first or pick another name")
  end
  local blocks = rex.call("session.list_blocks", { session_id = SID })
  for _, b in ipairs((blocks and blocks.blocks) or {}) do
    if b.label == name then
      fail("a block labeled " .. name .. " already exists in this session"
        .. ((old and old.left_open) and "; it's the tab that close left open, so close that tab or pick another name" or ""))
    end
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
  run({ "sh", "-c", 'rm -f "$1"/out*.md "$1"/brief.md', "rex-worker", dir })
  local brief = dir .. "/brief.md"
  local out = dir .. "/out.md"
  -- Spell out the result path, so a worker can read it without a shell.
  brief_text = (brief_text or ""):gsub("%${?REX_WORKER_OUT}?", function() return out end)
  write_file(brief, brief_text)

  local m = {
    name = name, cmd = cmd, cwd = cwd, dir = dir, brief = brief, out = out,
    worktree = worktree, session_id = SID, turn = 1, depth = DEPTH + 1,
    record_id = PARENT_ID and (PARENT_ID .. "/" .. name) or name,
    pane = PANE, started_at = now(), placement = placement,
    window_close = (placement ~= "rows") and window_close or nil,
  }
  -- Only rows placement writes rows, so only it needs the pane's tty.
  if placement == "rows" then m.tty = pane_tty() end

  -- The agent runs through the user's login shell, which sets PATH, and its
  -- command line is parsed by sh. Rex adds its own REX_* variables.
  local wenv = {
    REX_WORKER_BRIEF = brief, REX_WORKER_OUT = m.out,
    REX_WORKERS_SESSION = SID, REX_WORKERS_RUN = dir .. "/run",
    REX_WORKERS_DEPTH = tostring(DEPTH + 1), REX_WORKERS_SCRIPT = SCRIPT,
    REX_WORKERS_ID = m.record_id, REX_WORKERS_TTY = m.tty or false,
    REX_WORKERS_PANE = PANE or false,
    REX_WORKERS_PLACEMENT = placement, REX_WORKERS_WINDOW_CLOSE = window_close,
  }
  local options = {
    command = { "sh", "-c", cmd }, cwd = cwd, env = wenv,
    exit = { on_completion = false },
  }
  local layout = { block = { flavor = SHELL_FLAVOR, label = name, options = options } }
  if placement == "windows" then
    -- A background tab labeled with the name; focus stays where it is.
    local w, err = rex.call("session.new_window", {
      session_id = SID, focus = false, window_label = name, layout = layout,
    })
    if w == nil or not w.window_id then fail("new_window: " .. tostring(err)) end
    m.block_id = w.block_ids and w.block_ids[1]
    m.window_id = w.window_id
  elseif placement == "floating" then
    -- A floating pane over the orchestrator's window, minimized at once to a
    -- chip; focus stays where it is.
    m.window_id = window_of(PANE)
    local l, err = rex.call("session.new_layer", {
      session_id = SID, window_id = m.window_id, focus = false,
      bounds = { 0.1, 0.1, 0.8, 0.8 }, layout = layout,
    })
    if l == nil or not l.layer_id then fail("new_layer: " .. tostring(err)) end
    m.block_id = l.block_ids and l.block_ids[1]
    m.layer_id = l.layer_id
    save_meta(m)
    local _, merr = rex.call("session.set_layer_state", {
      session_id = SID, layer_id = m.layer_id, state = "minimized",
    })
    if merr then
      rex.call("block.close", { session_id = SID, block_id = m.block_id })
      fail("set_layer_state: " .. tostring(merr))
    end
  end
  if placement ~= "rows" then
    save_meta(m)
    -- The tab or pane shows the agent's own status, and wait follows events
    -- itself, so there is no row to mirror and no watcher.
    return emit({
      name = name, block_id = m.block_id, window_id = m.window_id, layer_id = m.layer_id,
      placement = placement, window_close = window_close, record_id = m.record_id, cwd = cwd,
      brief = brief, out = m.out, dir = dir, run = RUN, worktree = worktree,
    })
  end

  -- A detached block runs in no window until op=show places it.
  options.size = SIZE
  local r, err = rex.call("session.new_block", block_args(options, name))
  if r == nil or not r.block_id then fail("new_block: " .. tostring(err)) end
  m.block_id = r.block_id
  save_meta(m)
  local first = brief_text:match("[^\n]*%S[^\n]*")
  post(m, "working", nil, first and trim(first:gsub("^[#%*_>%s]+", "")) or name)

  -- The watcher keeps the row current until the worker's terminal closes.
  local w, werr = rex.call("session.new_block", block_args({
    command = { rex_bin(), "do", "-s", SID, SCRIPT, "op=watch", "name=" .. name, "run=" .. RUN },
    shell = "none", cwd = dir, exit = { on_completion = true },
  }, name .. ":watch"))
  if w == nil or not w.block_id then
    rex.call("block.close", { session_id = SID, block_id = m.block_id })
    post(m, "clear")
    fail("watcher new_block: " .. tostring(werr))
  end
  m.watch_block_id = w.block_id
  save_meta(m)

  emit({
    name = name, block_id = m.block_id, watch_block_id = m.watch_block_id, placement = placement,
    record_id = m.record_id, tty = m.tty, cwd = cwd, brief = brief, out = m.out,
    dir = dir, run = RUN, worktree = worktree,
  })
end

-- Runs in the watcher's hidden terminal for as long as the worker's terminal
-- is open, and mirrors the worker's record onto its row.
function ops.watch()
  local name = str(A.name) or fail("watch needs name=")
  local m = load_meta(name) or fail("no worker named " .. name)
  local B = m.block_id

  local function mirror(rec, exit_code)
    if rec and rec.state then
      post(m, rec.state, rec.kind, rec.msg, rec.effective_app or rec.app)
      m.app = rec.effective_app or rec.app or m.app
    elseif exit_code ~= nil then
      if exit_code == 0 then post(m, "done", nil, "exited", m.app)
      else post(m, "error", nil, "exit " .. tostring(exit_code), m.app) end
    end
  end

  local function sync(ctx)
    if ctx.block_id ~= B then return end
    local rec = worker_record(m)
    if rec then mirror(rec) else post(m, "idle", nil, "", m.app) end
  end
  rex.on("terminal.program_status_changed", sync)
  rex.on("terminal.program_status_removed", sync)
  rex.on("terminal.child_exited", function(ctx, ev)
    if ctx.block_id ~= B then return end
    mirror(worker_record(m), ev.exit_code or 0)
  end)
  rex.on("block_closed", function(ctx, ev)
    if ev.block_id ~= B then return end
    local cur = load_meta(name)
    if not (cur and cur.closed) then post(m, "error", nil, "terminal closed", m.app) end
    rex.stop(0)
  end)

  -- Catch up with anything reported before the handlers were in place.
  local p = probe(m)
  if p == nil then rex.stop(0) return end
  local rec = worker_record(m)
  if rec then mirror(rec) elseif p.last_exit then mirror(nil, p.last_exit.exit_code or 0) end
end

-- How the orchestrator should treat a status, or nil while the worker works.
--   finished:  done and out.md written, or exited 0 with out.md
--   attention: blocked, idle, or done without out.md (a plain-text question)
--   failed:    error, exited otherwise, or terminal closed
local function result_of(m, s)
  local out = exists(m.out)
  if s.state == "done" then return out and "finished" or "attention" end
  if s.state == "blocked" or s.state == "idle" then return "attention" end
  if s.state == "error" or s.state == "closed" then return "failed" end
  if s.state == "exited" then return (s.exit_code == 0 and out) and "finished" or "failed" end
  return nil
end

local function report(m, s, res)
  local r = {
    name = m.name, state = s.state, kind = s.kind, msg = s.msg, app = s.app,
    exit_code = s.exit_code, result = res or "working",
    out = m.out, out_exists = exists(m.out), block_id = m.block_id,
  }
  if s.open then r.screen = screen(m, 40) end
  return r
end

-- An idle report counts once it has held this long: agents such as Claude
-- Code report idle for a moment at startup before they start working.
local IDLE_GRACE = 3
local SCREEN_SETTLE = 1

function ops.wait()
  local names = list_arg(A.names or A.name)
  local timeout = tonumber(A.timeout or 540) or fail("timeout must be a number of seconds")
  local want_all = truthy(A.all)
  local targets = {}
  if #names > 0 then
    for _, n in ipairs(names) do targets[#targets + 1] = load_meta(n) or fail("no worker named " .. n) end
  else
    for _, m in ipairs(all_metas()) do
      if not m.closed then targets[#targets + 1] = m end
    end
  end

  local by_block, settled, pending = {}, {}, 0
  local finished = false
  for _, m in ipairs(targets) do by_block[m.block_id] = m end

  local function finish(timed_out)
    if finished then return end
    finished = true
    local out, rank, worst = array(), { finished = 0, attention = 1, failed = 2 }, nil
    for _, m in ipairs(targets) do
      local s = settled[m.name]
      if s then
        m.reported = signature(s.status)
        save_meta(m)
        out[#out + 1] = report(m, s.status, s.result)
        if not worst or rank[s.result] > rank[worst] then worst = s.result end
      else
        out[#out + 1] = report(m, status(m), nil)
      end
    end
    local code = 0
    if worst == "failed" then code = 3
    elseif worst == "attention" then code = 4
    elseif worst == nil and timed_out then code = 5 end
    emit({ run = RUN, timed_out = timed_out and worst == nil or nil, workers = out }, code)
  end

  local function done_waiting()
    if pending == 0 then return true end
    return not want_all and next(settled) ~= nil
  end

  -- Look at a worker's current status, settle it if it needs the orchestrator,
  -- and finish when enough workers have settled.
  local idle_timer = {}
  local function check(m, idle_ok)
    if finished or settled[m.name] then return end
    local s = status(m)
    if m.reported and signature(s) == m.reported then return end
    local res = result_of(m, s)
    if s.state == "idle" and not idle_ok then
      if not idle_timer[m.name] then
        idle_timer[m.name] = rex.after(IDLE_GRACE, function()
          idle_timer[m.name] = nil
          check(m, true)
        end)
      end
      return
    end
    if not res then return end
    settled[m.name] = { status = s, result = res }
    pending = pending - 1
    -- Give the agent a moment to draw what it reported, so the screen
    -- in the report shows the question or prompt.
    if done_waiting() then rex.after(SCREEN_SETTLE, function() finish(false) end) end
  end

  local function on_block(ctx, ev)
    local id = ev.block_id or ctx.block_id
    local m = id and by_block[id]
    if m then check(m, false) end
  end
  -- Handlers first, so a change that lands during the checks below is still heard.
  rex.on("terminal.program_status_changed", on_block)
  rex.on("terminal.program_status_removed", on_block)
  rex.on("terminal.child_exited", on_block)
  rex.on("block_closed", on_block)

  pending = #targets
  if pending == 0 then finish(false) return end
  for _, m in ipairs(targets) do check(m, false) end
  if not finished and timeout > 0 then rex.after(timeout, function() finish(true) end) end
end

-- Keys for reply keys=, by name. Anything else is sent as typed.
local KEYS = {
  enter = "\r", ["return"] = "\r", esc = "\27", escape = "\27", tab = "\t",
  space = " ", backspace = "\127", up = "\27[A", down = "\27[B",
  right = "\27[C", left = "\27[D", ["ctrl-c"] = "\3",
}

function ops.reply()
  local name = str(A.name) or fail("reply needs name=")
  local m = load_meta(name) or fail("no worker named " .. name)
  if m.closed or probe(m) == nil then fail("worker " .. name .. "'s terminal is closed") end
  local text = str(A.text)
  if A.text_file then
    text = read_file(abspath(str(A.text_file))) or fail("can't read " .. str(A.text_file))
  end
  local keys = list_arg(A.keys)
  if (not text or text == "") and #keys == 0 then fail("reply needs text=, text_file= or keys=") end

  -- A new turn writes a new out.md; keep the last one as out.<turn>.md.
  local previous
  if exists(m.out) then
    previous = m.dir .. "/out." .. (m.turn or 1) .. ".md"
    os.rename(m.out, previous)
    m.turn = (m.turn or 1) + 1
    save_meta(m)
  end

  local function write(data)
    local _, err = tcall(m, "write", { data = data })
    if err then fail("write: " .. tostring(err)) end
  end
  if text and text ~= "" then
    -- Text and Enter go as separate writes, so the agent doesn't take Enter
    -- as part of a paste.
    write((text:gsub("\r?\n$", "")))
    rex.sleep(0.3)
    write("\r")
  end
  for i, k in ipairs(keys) do
    if i > 1 or text then rex.sleep(0.15) end
    write(KEYS[k:lower()] or k)
  end
  emit({ name = name, sent = { text = text, keys = (#keys > 0) and array(keys) or nil },
    previous_out = previous })
end

function ops.close()
  local names = list_arg(A.names or A.name)
  local force = truthy(A.force)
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
    if m.closed then
      post(m, "clear")
      if named[m.name] then kept[#kept + 1] = { name = m.name, reason = "already closed" } end
    else
      local s = status(m)
      if (s.state == "working" or s.state == "starting") and not force then
        kept[#kept + 1] = { name = m.name, state = s.state, reason = "working; pass force=true to close it" }
      else
        close_worker(m, closed)
      end
    end
  end
  emit({ run = RUN, closed = closed, kept = kept })
end

-- Show a worker's terminal as a split below the orchestrator's pane, or
-- below anchor=, without closing it; hide detaches it again.
local function worker_arg(op)
  local name = str(A.name) or fail(op .. " needs name=")
  local m = load_meta(name) or fail("no worker named " .. name)
  if m.closed or probe(m) == nil then fail("worker " .. name .. "'s terminal is closed") end
  return m
end

function ops.show()
  local m = worker_arg("show")
  if m.placement == "windows" then
    local _, err = rex.call("session.focus_window", { session_id = SID, window_id = m.window_id })
    if err then fail("focus_window: " .. tostring(err)) end
    return emit({ name = m.name, block_id = m.block_id, window_id = m.window_id, shown = true })
  end
  if m.placement == "floating" then
    local _, err = rex.call("session.set_layer_state", { session_id = SID, layer_id = m.layer_id, state = "normal" })
    if err then fail("set_layer_state: " .. tostring(err)) end
    return emit({ name = m.name, block_id = m.block_id, layer_id = m.layer_id, shown = true })
  end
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
  if m.placement == "windows" then
    fail("worker " .. m.name .. " runs in its own tab (placement=windows), so there is nothing to hide; switch tabs instead")
  end
  if m.placement == "floating" then
    local _, err = rex.call("session.set_layer_state", { session_id = SID, layer_id = m.layer_id, state = "minimized" })
    if err then fail("set_layer_state: " .. tostring(err)) end
    return emit({ name = m.name, block_id = m.block_id, layer_id = m.layer_id, shown = false })
  end
  local _, err = rex.call("session.detach_block", { session_id = SID, block_id = m.block_id })
  if err then fail("detach_block: " .. tostring(err)) end
  emit({ name = m.name, block_id = m.block_id, shown = false })
end

-- Whether the user can see the worker's terminal: placed in a window, and for
-- a floating pane, not minimized.
local function shown_of(m, s, placement)
  if not s.open or placement[m.block_id] ~= "placed" then return false end
  if m.placement ~= "floating" then return true end
  local _, layer = locate(m.block_id)
  return layer ~= nil and layer.state ~= "minimized"
end

function ops.list()
  local out = array()
  local placement = {}
  local blocks = rex.call("session.list_blocks", { session_id = SID })
  for _, b in ipairs((blocks and blocks.blocks) or {}) do placement[b.block_id] = b.placement end
  local everything = truthy(A.all)
  for _, m in ipairs(all_metas()) do
    if everything or not m.closed then
      local s = status(m)
      out[#out + 1] = {
        name = m.name, state = s.state, kind = s.kind, msg = s.msg, app = s.app,
        exit_code = s.exit_code, result = result_of(m, s) or "working",
        placement = m.placement or "rows", window_id = m.window_id, layer_id = m.layer_id,
        left_open = m.left_open, open = s.open, shown = shown_of(m, s, placement),
        watching = (m.watch_block_id and placement[m.watch_block_id] ~= nil) or false,
        block_id = m.block_id, record_id = m.record_id, cmd = m.cmd, cwd = m.cwd,
        out = m.out, out_exists = exists(m.out), turn = m.turn, worktree = m.worktree,
      }
    end
  end
  emit({ run = RUN, session_id = SID, workers = out })
end

local op = str(A.op) or fail("pass op=start|wait|reply|show|hide|close|list")
local fn = ops[op] or fail("unknown op " .. op .. "; use start, wait, reply, show, hide, close or list")
fn()
