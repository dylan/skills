-- rex-worker.lua: run coding agents as interactive workers in Rex terminals,
-- each in a minimized floating pane over the orchestrator's window
-- (placement=floating, the default) or in its own background tab
-- (placement=windows).
--
--   rex do rex-worker.lua op=start name=review-api cmd='codex "$(cat "$REX_WORKER_BRIEF")"' brief_file=brief.md
--   rex do rex-worker.lua op=start name=review-api placement=windows window_close=manual cmd=... brief_file=brief.md
--   rex do rex-worker.lua op=wait
--   rex do rex-worker.lua op=reply name=review-api text="Use option B."
--   rex do rex-worker.lua op=reply name=review-api keys=down,enter
--   rex do rex-worker.lua op=show name=review-api
--   rex do rex-worker.lua op=hide name=review-api
--   rex do rex-worker.lua op=ack name=review-api "expected=$expected"
--   rex do rex-worker.lua op=close
--   rex do rex-worker.lua op=list
--
-- Workers report their own state with Program Status (OSC 7501) records on
-- their terminals, which Rex shows on the worker's pane or tab. The script
-- knows nothing about any agent: it follows those records through Rex events
-- and types into the worker's terminal when the orchestrator replies.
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
  local r = rex.exec({ "mktemp", path .. ".XXXXXXXX" })
  if not r or not r.ok then fail("cannot create temporary file for " .. path) end
  local tmp = trim(r.stdout)
  local f = assert(io.open(tmp, "wb"))
  assert(f:write(data))
  assert(f:close())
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

local function is_dir(path)
  return run({ "test", "-d", path }).ok
end

local function is_reg_file(path)
  return run({ "test", "-f", path }).ok
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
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
-- workers in the same session, under its own dir, one level deep, over the
-- top orchestrator's window.
local function env(k) local v = os.getenv(k); if v ~= "" then return v end end
A.session = A.session or env("REX_WORKERS_SESSION")
A.run = A.run or env("REX_WORKERS_RUN")
local DEPTH = tonumber(env("REX_WORKERS_DEPTH")) or 0
-- The orchestrator's pane, whose window floating workers open over.
local PANE = env("REX_WORKERS_PANE") or rex.block_id or env("REX_BLOCK")
-- Where workers run, and whether close closes a worker's tab or floating
-- pane; nested workers inherit both from their parent unless told otherwise.
local PLACEMENT = env("REX_WORKERS_PLACEMENT") or "floating"
local WINDOW_CLOSE = env("REX_WORKERS_WINDOW_CLOSE") or "auto"
local MAX_DEPTH = 2
local SCRIPT = abspath(debug.getinfo(1, "S").source)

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

local source = SCRIPT:match("^(.*)/")
local model = dofile(source .. "/recovery.lua")
local store = dofile(source .. "/registry.lua")
local state_home = env("REX_WORKERS_STATE") or (env("XDG_STATE_HOME") or HOME .. "/.local/state") .. "/rex-workers"
store.home, store.helper = state_home, source .. "/catalog.py"
local RUN = (A.run and abspath(A.run) or state_home .. "/" .. SID:gsub("^session:", "")):gsub("/+$", "")
local root, parent_id = RUN:match("^(.*)/attempts/%x+%-(A%d+)/run$")
root = root or RUN
local scope = parent_id and RUN or nil
local epoch = tonumber(A.epoch or env("REX_WORKERS_EPOCH"))
local project = abspath(str(A.cwd) or PWD)
local owner = rex.block_id
local db
local function reload()
  db = store.read(root) or fail("missing registry at " .. root)
end

local function parent_in(state)
  if parent_id then
    local m = model.find(state.attempts, parent_id)
    if not m or m.dir .. "/run" ~= RUN then fail("missing parent attempt") end
    return m
  end
end

local function authorize(state)
  model.authorize(state, owner, epoch, parent_in(state))
end

local function update(change, action)
  local reserve = action == "start"
  local function init(id)
    if parent_id then fail("missing parent run") end
    return model.new(id, project, owner)
  end
  local result
  db, result = store.update(root, reserve and init or nil, function(state, next_id)
    if db and db.id ~= state.id then fail("run changed, inspect again") end
    if A.op ~= "claim" then authorize(state) end
    if next_id and reserve and not A.task and not parent_id then
      state.replaces, state.id, state.version = state.id, next_id, 0
      state.tasks, state.attempts, state.project = {}, {}, project
    end
    return change(state)
  end, action)
  return result
end

-- Discovery never claims work. A session ID is a convenient default directory,
-- but a resumed run can contain attempts from more than one Rex session.
local function open_run()
  if DEPTH > 0 and (RUN ~= env("REX_WORKERS_RUN") or not parent_id) then
    fail("nested worker must use its inherited run")
  end
  if A.op == "runs" then
    if parent_id then fail("use the root coordinator for discovery") end
    local listing = store.runs()
    listing.runs = array(listing.runs)
    emit(listing)
    return false
  end
  db = store.read(root)
  local suffix = db and "/history-" .. db.id
  if suffix and root:sub(-#suffix) == suffix then
    if A.op ~= "list" and A.op ~= "resume" then fail("retained history is read-only") end
    RUN = root:sub(1, -#suffix - 1)
  end
  if not A.run and A.op == "resume" and not db then
    local runs, matching = store.runs().runs, {}
    for _, item in ipairs(runs) do
      if not item.done and item.project == project then matching[#matching + 1] = item.run end
    end
    if #matching ~= 1 then
      emit({ candidates = array(runs), complete = false, message = "select an existing run= explicitly" })
      return false
    end
    root, RUN = matching[1], matching[1]
    reload()
  end
  if not db and A.op ~= "start" then
    if A.op == "list" and not A.run then
      emit({ run = RUN, workers = array(), pending = array(), open_tasks = array(), complete = false })
      return false
    end
    fail("no registry at " .. root .. " (use op=runs or the original skill for pre-0.6 runs)")
  end
  if db and parent_id then parent_in(db) end
  return true
end

local function load_meta(name, dir)
  for i = #db.attempts, 1, -1 do
    local m = db.attempts[i]
    if m.scope == (dir or RUN) and m.name == name then return m end
  end
end

local function all_metas(dir)
  local out = {}
  for _, m in ipairs(db.attempts) do
    if m.scope == dir then out[#out + 1] = m end
  end
  return out
end

local function edit(observed, change)
  return update(function(state)
    local m = model.edit(state, observed)
    change(m, state)
    return m
  end)
end

local function begin(m, intent)
  return update(function(state) return model.begin(state, m, intent) end,
    intent.kind == "reply" and "reply" or nil)
end

-- The workers an op acts on: those named in names= or name=, whatever their
-- state, or else every open worker.
local function pick_targets()
  local names = list_arg(A.names or A.name)
  local targets = {}
  if #names > 0 then
    for _, n in ipairs(names) do targets[#targets + 1] = load_meta(n) or fail("no worker named " .. n) end
  else
    for _, m in ipairs(all_metas(RUN)) do
      if not m.closed then targets[#targets + 1] = m end
    end
  end
  return targets, #names > 0
end

---------------------------------------------------------------------------
-- Reading a worker's terminal

local function tcall(m, method, args)
  args = args or {}
  args.session_id = m.session_id or SID
  args.block_id = m.block_id
  return rex.block.call(TERMINAL, method, args)
end

-- The record that speaks for the worker, or nil. Agents report on their own
-- terminal: mostly the root record (no id), sometimes child records too, as
-- Codex does for its startup prompts (id=startup/trust). A blocked record
-- wins, since it means the worker waits on someone; then the root record;
-- then the newest child.
local function worker_record(m)
  local r, err = tcall(m, "program_status")
  if err then fail("program_status: " .. tostring(err)) end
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
  local proc, err = tcall(m, "process")
  if not proc then
    -- A failed RPC alone is not proof that a worker has disappeared.
    local sid = m.session_id or SID
    local r, list_err = rex.call("session.list_blocks", { session_id = sid })
    if not r then
      local listing = rex.call("session.list", {})
      if not listing then fail("list_blocks: " .. tostring(list_err)) end
      for _, session in ipairs(listing.sessions or {}) do
        if session.session_id == sid then fail("list_blocks: " .. tostring(list_err)) end
      end
      return nil
    end
    for _, b in ipairs(r.blocks or {}) do
      if b.block_id == m.block_id then fail("process: " .. tostring(err)) end
    end
  end
  return proc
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

-- A changed file is a different result even if the terminal never changes.
-- Hash the same bytes we will archive. Polling never writes a snapshot.
local function output(s, path)
  local file = io.open(path, "rb")
  if not file then s.out_exists = false return s end
  local limit = 2 * 1024 * 1024
  local bytes = file:read(limit + 1) or ""
  file:close()
  if #bytes > limit then
    s.out_exists, s.oversize, s.msg = true, true, "result exceeds 2 MiB, inspect " .. path
    return s
  end
  local hashed = rex.exec({ "python3", "-I", "-c",
    "import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())" }, { stdin = bytes })
  local hash = hashed and hashed.ok and trim(hashed.stdout):match("^(%x+)$")
  if not hash or #hash ~= 64 then fail("could not hash " .. path) end
  s.out_exists, s.digest, s.bytes = true, hash, bytes
  return s
end

-- Repeated deliveries only need one provisional copy. The storage helper
-- checks the digest again and publishes immutable evidence at collection.
local function offer(m, s)
  if not s.bytes then return nil end
  local path = m.dir .. "/offered.md"
  write_file(path, s.bytes)
  return path
end

local function status(m, live)
  if m.closed then return { state = "closed", open = false, out_exists = exists(m.out) } end
  if not live and m.intent then return { state = "uncertain", open = false, msg = "inspect " .. m.intent.kind } end
  local p = probe(m)
  if not p then return output({ state = "closed", open = false }, m.out) end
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
  return output(s, m.out)
end

local function token(m, s) return model.observe(m, s).token end
local function collected(m, s) return model.observe(m, s).collected end

local function report(m, s, res)
  local observation = model.observe(m, s)
  local id = observation.token
  local receipt = observation.collected and m.receipt
  return {
    name = m.name, state = s.state, kind = s.kind, msg = s.msg, app = s.app,
    task = m.task, attempt = m.id, session_id = m.session_id, operation = m.intent and m.intent.kind,
    exit_code = s.exit_code, result = m.closed_result or res or "working",
    expected = not m.closed and id or nil,
    reported = read_file(m.dir .. "/.reported") == id,
    collected = observation.collected, child = receipt and receipt.child or nil,
    evidence = receipt and receipt.evidence or nil,
    closed = m.closed or false,
    out = m.out, out_exists = s.out_exists, block_id = m.block_id,
  }
end

local ops = {}

function ops.ack()
  local name = str(A.name) or fail("ack needs name=")
  local m = load_meta(name) or fail("no worker named " .. name)
  if m.closed then fail("worker is closed") end
  local s = status(m)
  local result = model.observe(m, s).result
  if not A.expected or A.expected ~= token(m, s) then
    fail("ack needs the current expected= from wait, list or resume")
  end
  if result ~= "finished" and result ~= "failed" then
    fail("ack only accepts a finished or failed result")
  end
  authorize(db)
  local evidence = s.digest and (m.dir .. "/result-" .. s.digest .. ".md")
  m = update(function(state)
    local row = model.collect(state, m, A.expected, result, evidence, str(A.disposition), str(A.followup))
    if evidence then state.capture = row.id end
    return row
  end)
  emit(report(m, s, result))
end

function ops.claim()
  if parent_id or not A.run then fail("claim needs the root run= and epoch=") end
  update(function(state) model.claim(state, owner, epoch, str(A.reason)) end)
  emit({ run = RUN, owner = db.owner, epoch = db.epoch })
end

function ops.resolve()
  local row = update(function(state)
    return model.resolve(state, str(A.task), str(A.outcome) or "resolved", str(A.reason), scope)
  end)
  emit({ task = row, epoch = db.epoch })
end

-- An interruption may leave the external action applied with no confirmation.
-- The coordinator supplies inspected evidence. Never replay a launch or input.
function ops.reconcile()
  local m = model.find(db.attempts, str(A.attempt)) or fail("reconcile needs attempt=")
  if scope and scope ~= m.scope then fail("attempt outside this scope") end
  local op = m.intent or fail("no outstanding operation")
  if tonumber(A.rev) ~= m.rev then fail("reconcile needs the current rev=") end
  local reason = str(A.reason)
  if not reason or not reason:find("%S") then fail("reconcile needs reason=") end
  local confirmed = A.action == "confirm"
  if not confirmed and A.action ~= "absent" then fail("action must be confirm or absent") end
  if op.kind == "start" and confirmed then
    local id = str(A.block_id) or fail("inspect the launch and provide block_id=")
    local res = rex.call("session.list_blocks", { session_id = m.session_id })
    local found
    for _, b in ipairs(res and res.blocks or {}) do
      if b.block_id == id and b.label == m.name then found = true end
    end
    if not found then fail("cannot verify that worker in its session") end
  elseif op.kind == "close" and not op.left_open then
    local alive = probe(m) ~= nil
    if alive == confirmed then fail("decision conflicts with live block state") end
  end
  local archived = exists(m.dir .. "/out." .. m.turn .. ".md")
  local current = edit(m, function(row, state)
    row.recovery = { reason = reason, operation = op.kind, action = A.action }
    if op.kind == "start" then
      if confirmed then
        for _, other in ipairs(state.attempts) do
          if other.block_id == A.block_id and not other.closed then fail("block already tracked") end
        end
        row.block_id = A.block_id
      else
        row.closed, row.closed_result = true, "failed"
      end
    elseif op.kind == "close" and confirmed then
      model.finish(row, state)
    elseif op.kind == "reply" then
      if confirmed then row.replied = op.token end
      if op.next_turn and archived then row.turn = op.next_turn end
    end
    row.intent = nil
  end)
  emit({ attempt = current.id, task = current.task, action = A.action, epoch = db.epoch })
end

-- The window that holds a block, and the floating layer it's in, or nil when
-- the block isn't placed in this session.
local function view(sid)
  local v, err = rex.call("session.view", { session_id = sid or SID })
  if not v then fail("session.view: " .. tostring(err)) end
  return v
end

local function locate(block_id, snapshot)
  if not block_id then return nil end
  local v = snapshot or view()
  for _, w in ipairs((v and v.windows) or {}) do
    for _, l in ipairs(w.layers or {}) do
      for _, b in ipairs(l.blocks or {}) do
        if b.block_id == block_id then return w.window_id, l end
      end
    end
  end
  return nil
end

-- A finished parent may still have a child working or awaiting a decision.
local function active_descendant(m)
  for _, child in ipairs(all_metas(m.dir .. "/run")) do
    if not child.closed then
      local s = status(child)
      if not collected(child, s) then return child.name end
      local active = active_descendant(child)
      if active then return active end
    end
  end
end

-- Close a worker: first every open worker it started (its nested run), then
-- its terminal. Under window_close=manual its tab or pane stays open and the
-- script only stops tracking it; the user reads it and closes it by hand.
local function close_worker(m, closed, parent)
  for _, c in ipairs(all_metas(m.dir .. "/run")) do
    if not c.closed then close_worker(c, closed, m.name) end
  end
  local s = status(m)
  local force = truthy(A.force)
  if not force and not collected(m, s) then
    fail("worker " .. m.name .. " changed during cleanup, inspect the run")
  end
  local left_open = (m.window_close == "manual" and s.open) or nil
  local observation = model.observe(m, s)
  m = begin(m, { kind = "close", phase = "closing", force = force, left_open = left_open,
    token = observation.token, result = observation.result or "working" })
  if not force and token(m, status(m, true)) ~= observation.token then
    edit(m, function(row) row.intent = nil end)
    fail("worker changed before close, inspect the run")
  end
  if not left_open and m.block_id and s.open then
    local _, err = rex.call("block.close", { session_id = m.session_id, block_id = m.block_id })
    if err then fail("close " .. m.name .. ": " .. tostring(err)) end
  end
  edit(m, model.finish)
  closed[#closed + 1] = { name = m.name, state = s.state, parent = parent, left_open = left_open }
end

-- Run the agent's terminal in a background tab or a minimized floating pane.
-- The saved intent survives a lost launch response.
local function launch(m, layout)
  if m.placement == "windows" then
    -- A background tab labeled with the name; focus stays where it is.
    local w, err = rex.call("session.new_window", {
      session_id = SID, idempotency_key = m.intent.key, focus = false, window_label = m.name, layout = layout,
    })
    if w == nil or not w.window_id then fail("new_window: " .. tostring(err)) end
    m.window_id = w.window_id
    m.block_id = w.block_ids and w.block_ids[1]
    return
  end
  -- A floating pane over the orchestrator's window, minimized at once to a
  -- chip; focus stays where it is.
  local l, err = rex.call("session.new_layer", {
    session_id = SID, idempotency_key = m.intent.key, window_id = (locate(PANE)), focus = false,
    bounds = { 0.1, 0.1, 0.8, 0.8 }, layout = layout,
  })
  if l == nil or not l.layer_id then fail("new_layer: " .. tostring(err)) end
  m.layer_id = l.layer_id
  m.block_id = l.block_ids and l.block_ids[1]
  m.window_id = (locate(m.block_id))
  local _, merr = rex.call("session.set_layer_state", {
    session_id = SID, layer_id = m.layer_id, state = "minimized",
  })
  if merr then fail("set_layer_state: " .. tostring(merr)) end
end

---------------------------------------------------------------------------
-- One detached Rex terminal per run. It observes workers but never consumes
-- wait results, answers prompts, or writes worker metadata.

local function watch_options()
  if A.execution and A.execution ~= "supervised" and A.execution ~= "detached" then
    fail("execution must be supervised or detached")
  end
  local function flag(key)
    if A[key] == nil or truthy(A[key]) then return true end
    if A[key] == false or A[key] == "false" then return false end
    fail(key .. " must be true or false")
  end
  if not flag("watchdog") then return nil end
  local opts = { notifications = flag("notifications"), detached = A.execution == "detached" }
  for key, default in pairs({ question_timeout = 30, idle_timeout = 60,
                              unattended_timeout = 60, stall_timeout = 600 }) do
    local n = tonumber(A[key] or default)
    if not n or n < 1 or n % 1 ~= 0 then fail(key .. " must be a positive integer") end
    opts[key] = n
  end
  return opts
end

-- A short, stable label private to this run. Block IDs sort by creation
-- time, so concurrent starts can elect the same watcher without a lock.
local function watch_label()
  local h = 0
  for i = 1, #RUN do h = (h * 131 + RUN:byte(i)) % 4294967291 end
  return string.format("watchdog:%08x", h)
end

local function watch_block()
  local r, err = rex.call("session.list_blocks", { session_id = SID })
  if not r then fail("list_blocks: " .. tostring(err)) end
  local label, first = watch_label()
  for _, b in ipairs(r.blocks or {}) do
    if b.label == label and (not first or b.block_id < first) then
      local proc = probe(b)
      if proc and not proc.last_exit then first = b.block_id end
    end
  end
  return first
end

local function ensure_watch()
  if not watch_block() then
    local block, err = rex.call("session.new_block", {
      session_id = SID, flavor = SHELL_FLAVOR, label = watch_label(),
      options = {
        command = { "sh", "-c", 'exec rex --autostart=false do -s "$1" -b "$REX_BLOCK" "$2" op=watch "run=$3"',
                    "rex-watch", SID, SCRIPT, RUN },
        cwd = HOME, env = { REX_WORKERS_STATE = state_home },
      },
    })
    if not block or not block.block_id then fail("new_block: " .. tostring(err)) end
  end
  -- A new block is not proof that the Lua listener started. Concurrent launches
  -- must all return the elected listener's ID, not their own transient tab.
  for _ = 1, 50 do
    local id = read_file(RUN .. "/.watchdog-ready")
    if id and id == watch_block() then return id end
    rex.sleep(0.1)
  end
  fail("watchdog did not confirm startup; inspect the detached watchdog with rex capture")
end

function ops.watchdog()
  for _, m in ipairs(all_metas(RUN)) do
    if m.watch and not m.closed and probe(m) then
      emit({ run = RUN, watchdog_block = ensure_watch() })
      return
    end
  end
  fail("no open workers with watchdog enabled")
end

-- A separate lease per worker lets the watcher distinguish a long wait
-- from an orchestrator that returned or crashed. These files never change a task.
local function heartbeat(targets)
  local interval
  for _, m in ipairs(targets) do
    if m.watch and m.block_id and not m.watch.detached and not m.closed then
      interval = math.min(interval or 15, m.watch.unattended_timeout / 3)
      local f = io.open(m.dir .. "/.waiting", "w")
      if f then
        f:write(m.block_id, " ", tostring(os.time()))
        f:close()
      end
    end
  end
  return interval
end

local function alert(m, reason, hint)
  local text = m.name .. ": " .. reason
  local line = hint and (text .. "  (" .. hint .. ")") or text
  print(os.date("%H:%M:%S") .. "  " .. line)
  if not m.watch.notifications then return end
  -- Only fixed reasons and the validated worker name leave the terminal.
  if exists("/usr/bin/osascript") then
    local r = rex.exec({ "/usr/bin/osascript", "-e", "on run argv",
      "-e", 'display notification (item 1 of argv) with title "Rex Workers"',
      "-e", "end run", text })
    if r and r.ok then return end
  end
  io.write("\7")
  io.flush()
end

-- Sample cheap filesystem/git activity for silent headless workers at the
-- stall-check cadence so commits or edited files count as progress.
local function work_activity(m)
  local out_size = -1
  if m.out then
    local f = io.open(m.out, "rb")
    if f then
      out_size = f:seek("end") or 0
      f:close()
    end
  end
  local git_part = ""
  if m.cwd and (m.worktree or is_dir(m.cwd .. "/.git") or is_reg_file(m.cwd .. "/.git")) then
    local head = rex.exec({ "git", "-C", m.cwd, "rev-parse", "--verify", "-q", "HEAD" })
    local st = rex.exec({ "git", "-C", m.cwd, "status", "--porcelain" })
    git_part = (head and head.ok and trim(head.stdout) or "") .. "|" .. (st and st.ok and st.stdout or "")
  end
  return tostring(out_size) .. "|" .. git_part
end

-- The worker owns its own Activity records. Only surface problems the
-- watchdog inferred independently, using a fixed reason and worker name.
local function activity(message)
  local seq = "state=idle:app=rex-workers"
  if message then
    local encoded = rex.exec({ "base64" }, { stdin = message })
    if not encoded or not encoded.ok then return end
    seq = "state=blocked:kind=question:app=rex-workers:msg=" .. encoded.stdout:gsub("%s", "")
  end
  io.write("\27]7501;" .. seq .. "\27\\")
  io.flush()
end

function ops.watch()
  local tracked, ready, published = {}, false, nil
  local function inspect(m, s)
    local now, opts = os.time(), m.watch
    local t = tracked[m.block_id] or { name = m.name, since = now, last_wait = now }
    tracked[m.block_id] = t
    local result = model.observe(m, s).result
    local state = table.concat({s.state, s.kind or "", s.record or "", s.msg or "", result or ""}, "|")
    if result == "finished" or result == "failed" then
      if collected(m, s) then
        t.state, t.issue, t.unattended = nil, nil, nil
        return
      end
      state = token(m, s)
    end
    if t.state ~= state then
      t.state, t.since, t.warned, t.sample_at = state, now, nil, nil
    end
    local reason, hint
    if result == "failed" then reason = "worker failed"
    elseif result == "finished" then
      if not opts.detached and now - t.since >= opts.unattended_timeout then
        reason = "finished result not collected"
        hint = "rex do rex-worker.lua op=list run=" .. shell_quote(RUN)
      end
    elseif result == "attention" then
      if s.kind == "permission" then reason = "permission requested"
      elseif s.kind == "auth" then reason = "sign-in required"
      elseif s.state == "idle" then
        if not exists(m.out) and now - t.since >= opts.idle_timeout then reason = "idle without output" end
      elseif now - t.since >= opts.question_timeout then reason = "waiting for an answer" end
    elseif not result then
      -- A fresh status is progress. Sample the screen and workspace activity
      -- occasionally for quiet programs, including a final check at the stall deadline.
      local sig = model.observe(m, s).signature
      if sig ~= t.signature or not t.sample_at or now >= t.sample_at then
        local lines = screen(m, 12)
        local act = work_activity(m)
        if sig ~= t.signature or lines ~= t.lines or act ~= t.activity or not t.sample_at then
          t.signature, t.lines, t.activity, t.changed, t.warned = sig, lines, act, now, nil
        end
        local interval = math.max(1, math.min(30, math.floor(opts.stall_timeout / 3)))
        t.sample_at = now + interval
        if now - t.changed < opts.stall_timeout then
          t.sample_at = math.min(t.sample_at, t.changed + opts.stall_timeout)
        end
      end
      if now - t.changed >= opts.stall_timeout then reason = "no visible progress" end
    end
    if reason and not t.warned then
      t.warned = true
      alert(m, reason, hint)
    end
    if not opts.detached then
      local id, stamp = (read_file(m.dir .. "/.waiting") or ""):match("^(%S+) (%d+)$")
      if id == m.block_id then t.last_wait = tonumber(stamp) end
      if result or now - t.last_wait < opts.unattended_timeout then
        t.unattended = nil
      elseif not t.unattended and not result then
        t.unattended = true
        alert(m, "no active wait from the orchestrator",
          "rex do rex-worker.lua op=wait timeout=0 run=" .. shell_quote(RUN) .. " names=" .. m.name)
      end
    end
    t.issue = nil
    if s.state ~= "blocked" and s.state ~= "error" then
      t.issue = reason or (t.unattended and "no active wait from the orchestrator")
    end
  end

  local function scan()
    local prior = db.id
    db = store.read(root)
    if not db then rex.stop(0) return end
    if prior ~= db.id then tracked = {} end
    if watch_block() ~= rex.block_id then rex.stop(0) return end
    local active, any_open, message = {}, false, nil
    for _, m in ipairs(all_metas(RUN)) do
      if m.watch and not m.closed and m.block_id then
        local s = status(m)
        -- Keep the deduplication record for an externally closed terminal
        -- while other workers continue. A normal close already marked it closed.
        inspect(m, s)
        local issue = tracked[m.block_id].issue
        if issue and not message then message = m.name .. ": " .. issue end
        active[m.block_id] = true
        any_open = any_open or s.open or m.intent ~= nil
      end
    end
    for id in pairs(tracked) do if not active[id] then tracked[id] = nil end end
    if message ~= published then
      activity(message)
      published = message
    end
    if not any_open then rex.stop(0) return end
    if not ready then
      write_file(RUN .. "/.watchdog-ready", rex.block_id)
      ready = true
    end
  end

  local function changed(ctx, ev)
    local id = ev.block_id or ctx.block_id
    local t = tracked[id]
    if not t then return end
    reload()
    local m = load_meta(t.name)
    if m and m.watch and not m.closed and m.block_id == id then
      local s = status(m)
      -- Allow a concurrent close operation to finish saving its metadata.
      if s.open then inspect(m, s) end
    end
  end
  rex.on("terminal.program_status_changed", changed)
  rex.on("terminal.program_status_removed", changed)
  rex.on("terminal.child_exited", changed)
  rex.on("block_closed", function(ctx, ev)
    if tracked[ev.block_id or ctx.block_id] then rex.after(0.25, scan) end
  end)
  -- Reconcile late starts, closes and elapsed thresholds, even without events.
  rex.every(2, scan)
  scan()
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
  if A.brief ~= nil and A.brief_file ~= nil then
    fail("pass either brief= or brief_file=, not both")
  end
  if A.brief ~= nil and type(A.brief) ~= "string" then
    fail("brief must be a string; pass brief_file= for a file")
  end
  local brief_text = A.brief
  if brief_text ~= nil then
    local candidate = trim(brief_text)
    if candidate ~= "" and not candidate:find("[\r\n]")
        and (candidate:match("%.md$") or candidate:match("^[/~%.]") or (candidate:find("/") and not candidate:find("%s")))
        and is_reg_file(abspath(candidate)) then
      fail("brief= looks like an existing file (" .. candidate .. "); pass brief_file= instead")
    end
  end
  if A.brief_file ~= nil then
    local p = abspath(str(A.brief_file))
    brief_text = read_file(p) or fail("can't read brief_file " .. p)
  end
  if not brief_text or trim(brief_text) == "" then
    fail("start needs brief= or brief_file= with the worker's brief")
  end
  if A.worktree ~= nil and A.worktree ~= true and A.worktree ~= "true"
      and A.worktree ~= false and A.worktree ~= "false" then
    fail("worktree must be true or false (worktree=true creates <repo>-<name>; use cwd= for an existing folder)")
  end
  local use_worktree = A.worktree == true or A.worktree == "true"
  local cwd = abspath(str(A.cwd) or PWD)
  if not is_dir(cwd) then fail("cwd is not a directory: " .. cwd) end
  local placement = str(A.placement) or PLACEMENT
  if placement ~= "floating" and placement ~= "windows" then
    fail("placement must be floating or windows: " .. placement)
  end
  local window_close = str(A.window_close) or WINDOW_CLOSE
  if window_close ~= "auto" and window_close ~= "manual" then
    fail("window_close must be auto or manual: " .. window_close)
  end

  -- Refuse a name an open worker or another block in the session already uses.
  local old = db and load_meta(name)
  if old and not old.closed then
    fail("worker " .. name .. " is still tracked; resolve and close it first or pick another name")
  end
  local blocks = rex.call("session.list_blocks", { session_id = SID }) or fail("cannot inspect blocks")
  for _, b in ipairs((blocks and blocks.blocks) or {}) do
    if b.label == name then
      fail("a block labeled " .. name .. " already exists in this session"
        .. ((old and old.left_open) and "; it's the tab or pane that close left open, so close it or pick another name" or ""))
    end
  end

  local spec = {
    session_id = SID, name = name, cmd = cmd, cwd = cwd, turn = 1,
    watch = watch_options(),
    started_at = os.date("!%Y-%m-%dT%H:%M:%SZ"), placement = placement, window_close = window_close,
  }
  -- Optional git worktree, a sibling of the repository's top level.
  if use_worktree then
    local top = run({ "git", "-C", cwd, "rev-parse", "--show-toplevel" })
    if not top.ok then fail("worktree=true but " .. cwd .. " is not in a git repository") end
    top = trim(top.stdout)
    local prefix = trim(run({ "git", "-C", cwd, "rev-parse", "--show-prefix" }).stdout)
    local path = top .. "-" .. name
    if is_dir(path) then fail("worktree path already exists: " .. path) end
    local branch = str(A.branch) or ("rex-workers/" .. name)
    spec.worktree = { path = path, branch = branch, base = str(A.base), repo = top }
    spec.cwd = (prefix ~= "") and (path .. "/" .. prefix:gsub("/$", "")) or path
  end

  local m = update(function(state)
    return model.reserve(state, root, RUN, parent_in(state), spec, brief_text, str(A.task))
  end, "start")
  local dir, brief = m.dir, m.dir .. "/brief.md"
  local ok, err = pcall(function()
    local made = run({ "sh", "-c", 'umask 077 && mkdir -p "$1/run"', "rex-workers", dir })
    if not made.ok then fail("cannot create " .. dir) end
    write_file(brief, (brief_text:gsub("%${?REX_WORKER_OUT}?", function() return m.out end)))

    local wt = m.worktree
    if wt then
      m = edit(m, function(row) row.intent.phase = "worktree" end)
      local argv = { "git", "-C", cwd, "worktree", "add", wt.path, "-b", wt.branch }
      if wt.base then argv[#argv + 1] = wt.base end
      local added = run(argv)
      if not added.ok then fail("worktree add failed: " .. trim(added.stderr)) end
    end
    m = edit(m, function(row) row.intent.phase = "launch" end)
    -- The agent runs through the user's login shell, which sets PATH, and its
    -- command line is parsed by sh. Rex adds its own REX_* variables.
    local options = {
      command = { "sh", "-c", cmd }, cwd = m.cwd, exit = { on_completion = false },
      env = {
        REX_WORKER_BRIEF = brief, REX_WORKER_OUT = m.out,
        REX_WORKERS_SESSION = SID, REX_WORKERS_RUN = dir .. "/run",
        REX_WORKERS_EPOCH = tostring(db.epoch), REX_WORKERS_STATE = state_home,
        REX_WORKERS_DEPTH = tostring(DEPTH + 1), REX_WORKERS_SCRIPT = SCRIPT,
        REX_WORKERS_PANE = PANE or false,
        REX_WORKERS_PLACEMENT = placement, REX_WORKERS_WINDOW_CLOSE = window_close,
      },
    }
    launch(m, { block = { flavor = SHELL_FLAVOR, label = name, options = options } })
    if not m.block_id then fail("missing launch block") end
    m = edit(m, function(row)
      row.block_id, row.layer_id, row.window_id = m.block_id, m.layer_id, m.window_id
      row.intent = nil
    end)
  end)
  if not ok then
    fail("inspect " .. m.id .. " with op=resume run=" .. root .. " before retrying: " .. tostring(err))
  end

  local watcher, warning
  if m.watch then
    local ready, result = pcall(ensure_watch)
    if ready then watcher = result else warning = tostring(result) end
  end
  emit({
    watchdog_block = watcher, watchdog_error = warning,
    attempt = m.id, task = m.task, epoch = db.epoch, run_id = db.id,
    name = name, block_id = m.block_id, window_id = m.window_id, layer_id = m.layer_id,
    placement = placement, window_close = window_close, cwd = m.cwd,
    brief = brief, out = m.out, dir = dir, run = RUN, worktree = m.worktree,
  })
end

-- An idle report counts once it has held this long: agents such as Claude
-- Code report idle for a moment at startup before they start working.
local IDLE_GRACE = 3
local SCREEN_SETTLE = 1

function ops.wait()
  local raw_timeout = A.timeout == nil and 540 or A.timeout
  local timeout = tonumber(raw_timeout)
  if not timeout or not (timeout >= 0) or timeout == math.huge then
    fail("timeout must be a non-negative number of seconds")
  end
  local want_all = truthy(A.all)
  local targets = pick_targets()
  local interval = heartbeat(targets)
  if interval then rex.every(interval, function() heartbeat(targets) end) end

  local idle, blocks = {}, {}
  local finished, settling, queued = false, false, false
  for _, m in ipairs(targets) do if m.block_id then blocks[m.block_id] = true end end

  -- Recheck after the screen settles, including the file. Done can precede
  -- out.md and the user can answer a prompt before we deliver the snapshot.
  local check
  local function snapshot(settled, deadline)
    reload()
    local observations, active, ready = {}, 0, 0
    for _, initial in ipairs(targets) do
      local m = load_meta(initial.name)
      if not m or m.dir ~= initial.dir then
        fail("worker " .. initial.name .. " replaced while waiting; inspect the run")
      end
      local s = status(m)
      local res = model.observe(m, s).result
      if s.state == "idle" then
        if not idle[m.name] then
          local timer = {}
          idle[m.name] = timer
          rex.after(IDLE_GRACE, function()
            if idle[m.name] == timer then
              timer.ready = true
              check()
            end
          end)
        end
        if not idle[m.name].ready then res = nil end
      else
        idle[m.name] = nil
      end
      if m.replied == token(m, s) then res = nil end
      local pending = not m.closed and not collected(m, s)
      if pending then
        active = active + 1
        if res then ready = ready + 1 end
      end
      observations[#observations + 1] = { worker = m, status = s, result = res, pending = pending }
    end

    local done = active == 0 or ready == active or (not want_all and ready > 0)
    if not done and not deadline then return end
    if ready > 0 and not settled and not deadline then
      if not settling then
        settling = true
        rex.after(SCREEN_SETTLE, function()
          settling = false
          check(true)
        end)
      end
      return
    end

    local out, pending, code = array(), array(), done and 0 or 5
    for _, observation in ipairs(observations) do
      local m, s, res = observation.worker, observation.status, observation.result
      if observation.pending then
        pending[#pending + 1] = m.name
        if res then
          write_file(m.dir .. "/.reported", token(m, s))
          if res == "failed" then code = 3
          elseif res == "attention" and code ~= 3 then code = 4 end
        end
      end
      local r = report(m, s, res)
      if res == "finished" or res == "failed" then r.evidence = r.evidence or offer(m, s) end
      if s.open then r.screen = screen(m, 40) end
      out[#out + 1] = r
    end
    finished = true
    emit({ run = RUN, timed_out = not done or nil, workers = out, pending = pending }, code)
  end

  -- An uncaught callback error leaves rex do listening indefinitely.
  check = function(settled, deadline)
    if finished then return end
    local ok, err = pcall(snapshot, settled, deadline)
    if not ok then
      finished = true
      emit({ run = RUN, error = tostring(err) }, 1)
    end
  end

  local function on_block(ctx, ev)
    if queued or not blocks[ev.block_id or ctx.block_id] then return end
    queued = true
    rex.after(0.05, function()
      queued = false
      check()
    end)
  end
  rex.on("terminal.program_status_changed", on_block)
  rex.on("terminal.program_status_removed", on_block)
  rex.on("terminal.child_exited", on_block)
  rex.on("block_closed", on_block)
  -- Filesystem changes alone do not send Rex events.
  rex.every(2, function() check() end)
  if timeout > 0 then rex.after(timeout, function() check(true, true) end) end
  check()
end

-- Rex encodes key events according to the live terminal's keyboard mode.
local KEYS = {
  enter = "enter", ["return"] = "enter", esc = "escape", escape = "escape",
  tab = "tab", space = "space", backspace = "backspace", up = "arrow_up",
  down = "arrow_down", right = "arrow_right", left = "arrow_left", ["ctrl-c"] = "key_c",
}

local function input(m, kind, payload)
  local _, err = rex.call("block.event", {
    session_id = m.session_id, block_id = m.block_id, event = { type = kind, payload = payload },
  })
  if err then fail("input failed, inspect the terminal before retrying: " .. tostring(err)) end
end

local function press(m, k)
  local name = KEYS[k:lower()]
  local mods, text
  if name == "key_c" then mods = "ctrl"
  elseif name == "space" then text = " "
  elseif not name then
    name, text = "unidentified", k
    if k:match("^%a$") then name = "key_" .. k:lower()
    elseif k:match("^%d$") then name = "digit_" .. k end
  end
  input(m, "key", { key = name, action = "press", mods = mods, text = text })
  input(m, "key", { key = name, action = "release", mods = mods })
end

-- The worker named in name=, which must still be open.
local function worker_arg(op)
  local name = str(A.name) or fail(op .. " needs name=")
  local m = load_meta(name) or fail("no worker named " .. name)
  if m.closed or probe(m) == nil then fail("worker " .. name .. "'s terminal is closed") end
  return m
end

function ops.reply()
  local m = worker_arg("reply")
  local text = str(A.text)
  if A.text_file then
    text = read_file(abspath(str(A.text_file))) or fail("can't read " .. str(A.text_file))
  end
  if text then text = text:gsub("\r?\n$", "") end
  if text == "" then text = nil end
  local keys = list_arg(A.keys)
  if not text and #keys == 0 then fail("reply needs text=, text_file= or keys=") end
  local s = status(m)
  if m.intent then fail("outstanding operation, inspect and reconcile it first") end
  if s.oversize then fail(s.msg) end
  if not s.open or s.exit_code ~= nil then fail("worker has exited") end
  local answered = token(m, s)
  if A.expected then
    if A.expected ~= answered then fail("worker changed; inspect it before replying") end
  elseif s.state ~= "starting" and read_file(m.dir .. "/.reported") ~= answered then
    fail("no current wait result; copy expected= from list or resume before replying")
  end
  if s.state ~= "starting" and m.replied == answered then
    fail("already replied to this status; inspect the worker")
  end

  local result = model.observe(m, s).result
  if (result == "finished" or result == "failed") and not collected(m, s) then
    fail("read and acknowledge the result with op=ack before starting another turn")
  end
  local previous
  m = begin(m, { kind = "reply", phase = text and "paste" or "keys", token = answered,
    next_turn = text and s.out_exists and (m.turn + 1) or nil })
  if token(m, status(m, true)) ~= answered then
    edit(m, function(row) row.intent = nil end)
    fail("worker changed before input, inspect the run")
  end
  if text then
    -- Some programs react to paste before Enter. Preserve the previous
    -- turn before either event and keep the intent on ambiguous delivery.
    if s.out_exists then
      previous = m.dir .. "/out." .. (m.turn or 1) .. ".md"
      assert(os.rename(m.out, previous))
    end
    input(m, "paste", { text = text })
    if previous then
      s.out_exists, s.digest = false, nil
    end
    m = edit(m, function(row) row.intent.phase = "enter" end)
    rex.sleep(0.3)
    press(m, "enter")
  end
  for i, k in ipairs(keys) do
    if i > 1 or text then rex.sleep(0.15) end
    press(m, k)
  end
  m = edit(m, function(row)
    if previous then row.turn = row.turn + 1 end
    row.intent = nil
    row.replied = token(row, s)
  end)
  emit({ name = m.name, sent = { text = text, keys = (#keys > 0) and array(keys) or nil },
    previous_out = previous })
end

function ops.close()
  local force = truthy(A.force)
  local targets, named = pick_targets()
  local closed, kept = array(), array()
  for _, m in ipairs(targets) do
    if m.intent then
      kept[#kept + 1] = { name = m.name, reason = "inspect and reconcile " .. m.intent.kind }
    elseif m.closed then
      if named then kept[#kept + 1] = { name = m.name, reason = "already closed" } end
    else
      local s = status(m)
      local active = not force and active_descendant(m)
      if active then
        kept[#kept + 1] = { name = m.name, reason = "active descendant: " .. active }
      elseif not force and not collected(m, s) then
        local result = model.observe(m, s).result
        local reason = not result and "working; pass force=true to close it"
          or result == "attention" and "pending prompt" or "uncollected result; use op=ack"
        kept[#kept + 1] = { name = m.name, state = s.state, reason = reason }
      else
        close_worker(m, closed)
      end
    end
  end
  emit({ run = RUN, closed = closed, kept = kept })
end

-- Follow the live block even after a user moves it to another tab or layer.
-- Do not raise, minimize or focus a stale launch-time container.
local function present(op)
  authorize(db)
  local m = worker_arg(op)
  local window, layer = locate(m.block_id, view(m.session_id))
  if not window then fail("worker is detached or no longer in this session") end
  local show = op == "show"
  if layer.kind == "floating" then
    if not show and #layer.blocks > 1 then fail("refusing to hide other panes in this layer") end
    local _, err = rex.call("session.set_layer_state", {
      session_id = m.session_id, layer_id = layer.layer_id, state = show and "normal" or "minimized",
      focus = false, raise = show,
    })
    if err then fail("set_layer_state: " .. tostring(err)) end
  elseif show then
    local _, err = rex.call("session.focus_block", { session_id = m.session_id, block_id = m.block_id })
    if err then fail("focus_block: " .. tostring(err)) end
  else
    fail("worker is tiled; only floating panes can be hidden")
  end
  emit({ name = m.name, block_id = m.block_id, window_id = window,
    layer_id = layer.kind == "floating" and layer.layer_id or nil, shown = show })
end

function ops.show() present("show") end
function ops.hide() present("hide") end

function ops.list()
  local snapshot = view()
  local everything = truthy(A.all)
  local watcher = watch_block()
  local out, pending = array(), array()
  for _, m in ipairs(all_metas(RUN)) do
    if everything or not m.closed then
      local s = status(m)
      local r = report(m, s, model.observe(m, s).result)
      local window, layer = locate(m.block_id, s.open and m.session_id ~= SID and view(m.session_id) or snapshot)
      local floating = layer and layer.kind == "floating"
      r.monitored = m.watch ~= nil and not m.closed
      r.placement = floating and "floating" or window and "windows" or s.open and "detached" or nil
      r.window_id, r.layer_id = window, floating and layer.layer_id or nil
      r.shown = s.open and layer ~= nil and layer.state ~= "minimized"
      r.left_open, r.open = m.left_open, s.open
      r.cmd, r.cwd, r.turn, r.worktree = m.cmd, m.cwd, m.turn, m.worktree
      out[#out + 1] = r
      if not r.closed and not r.collected then pending[#pending + 1] = m.name end
    end
  end
  if watcher ~= read_file(RUN .. "/.watchdog-ready") then watcher = nil end
  if A.op == "resume" and not watcher then
    for _, w in ipairs(out) do
      if w.monitored and w.open then watcher = ensure_watch() break end
    end
  end
  local full_brief = truthy(A.brief)
  local summary = model.summary(db, scope, { full_brief = full_brief })
  for _, key in ipairs({"tasks", "open_tasks", "uncertain", "cleanup"}) do array(summary[key]) end
  summary.run, summary.session_id, summary.workers = RUN, SID, out
  summary.pending, summary.watchdog_block = pending, watcher
  emit(summary)
end

ops.resume = ops.list
if not open_run() then return end
local fn = ops[str(A.op)] or fail("use start, wait, ack, reply, show, hide, close, list, resume, runs, claim, reconcile, resolve or watchdog")
fn()
