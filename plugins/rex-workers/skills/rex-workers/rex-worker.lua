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

local RUN = A.run and abspath(A.run) or nil
if not RUN then
  local tmp = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
  RUN = tmp .. "/rex-workers/" .. SID:gsub("^session:", "")
end
RUN = RUN:gsub("/+$", "")

-- A worker's meta from its directory, or nil.
local function read_meta(dir)
  local s = read_file(dir .. "/meta.json")
  if not s then return nil end
  local m = rex.json.decode(s)
  if m.session_id and m.session_id ~= SID then fail("worker belongs to another Rex session") end
  return m
end

local function load_meta(name, run_dir)
  if not name:match("^[a-z0-9][a-z0-9-]*$") or #name > 32 then return nil end
  return read_meta((run_dir or RUN) .. "/" .. name)
end

-- Every worker in a run directory, oldest first.
local function all_metas(dir)
  local out = {}
  if not is_dir(dir) then return out end
  local r = run({ "ls", "-1", dir })
  for entry in r.stdout:gmatch("[^\n]+") do
    local m = load_meta(entry, dir)
    if m then out[#out + 1] = m end
  end
  table.sort(out, function(a, b) return (a.started_at or "") < (b.started_at or "") end)
  return out
end

local function save_meta(m)
  write_file(m.dir .. "/meta.json", encode(m) .. "\n")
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
    local r, list_err = rex.call("session.list_blocks", { session_id = SID })
    if not r then fail("list_blocks: " .. tostring(list_err)) end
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

-- Where a worker stands now, from its terminal alone:
--   { state, kind, msg, app, updated_at, exit_code, open }
-- state is the worker's own record state, or "starting" before its first
-- report, "exited" when its program ended without leaving done or error, and
-- "closed" when its terminal is gone.
local function status(m)
  if m.closed then return { state = "closed", open = false, out_exists = exists(m.out) } end
  local p = probe(m)
  if p == nil then return { state = "closed", open = false, out_exists = exists(m.out) } end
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
  -- Use one observation across classification, dispatch and acknowledgement.
  s.out_exists = exists(m.out)
  return s
end

-- The terminal alone does not tell us when the worker publishes out.md.
local function signature(s)
  return table.concat({ s.state or "", s.kind or "", s.record or "", s.updated_at or "",
    tostring(s.exit_code or "") }, "|")
end

-- How the orchestrator should treat a status, or nil while the worker works.
--   finished:  done and out.md written, or exited 0 with out.md
--   attention: blocked, idle, or done without out.md (a plain-text question)
--   failed:    error, exited otherwise, done without out.md after the program
--              exited, or terminal closed
local function result_of(s)
  local out = s.out_exists
  if s.state == "done" then
    if out then return "finished" end
    -- Nothing is left to reply to once the program has exited.
    return s.exit_code ~= nil and "failed" or "attention"
  end
  if s.state == "blocked" or s.state == "idle" then return "attention" end
  if s.state == "error" or s.state == "closed" then return "failed" end
  if s.state == "exited" then return (s.exit_code == 0 and out) and "finished" or "failed" end
  return nil
end

-- Bind a reply to both the terminal and the observed turn, even if a
-- replacement worker has reused the name. No prompt text goes in the token.
local function token(m, s)
  return m.block_id .. "|" .. tostring(m.turn or 1) .. "|" .. signature(s)
    .. (s.out_exists and "|out" or "|no-out")
end

-- A wait may finish after its caller has gone away. Delivery and collection
-- have separate receipts so a late wait cannot overwrite an ack, reply or close.
local function collected(m, s)
  return read_file(m.dir .. "/.collected") == token(m, s)
end

local function report(m, s, res)
  local id = m.closed and m.closed_token or token(m, s)
  return {
    name = m.name, state = s.state, kind = s.kind, msg = s.msg, app = s.app,
    exit_code = s.exit_code, result = m.closed_result or res or "working",
    expected = not m.closed and id or nil,
    reported = read_file(m.dir .. "/.reported") == id,
    collected = read_file(m.dir .. "/.collected") == id,
    closed = m.closed or false,
    out = m.out, out_exists = s.out_exists, block_id = m.block_id,
  }
end

---------------------------------------------------------------------------
-- Ops

local ops = {}

-- Only the coordinator can say that it read a result. Never infer this
-- from a wait, a listing, a heartbeat or a terminal closing on its own.
function ops.ack()
  local name = str(A.name) or fail("ack needs name=")
  local m = load_meta(name) or fail("no worker named " .. name)
  if m.closed then fail("worker is closed") end
  local s = status(m)
  local result = result_of(s)
  if not A.expected or A.expected ~= token(m, s) then
    fail("ack needs the current expected= from wait, list or resume")
  end
  if result ~= "finished" and result ~= "failed" then
    fail("ack only accepts a finished or failed result")
  end
  if not collected(m, s) then write_file(m.dir .. "/.collected", A.expected) end
  emit(report(m, s, result))
end

-- The window that holds a block, and the floating layer it's in, or nil when
-- the block isn't placed in this session.
local function view()
  local v, err = rex.call("session.view", { session_id = SID })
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
  -- A user may have started another turn during the nested cleanup.
  if not truthy(A.force) and not collected(m, s) then
    fail("worker " .. m.name .. " changed during cleanup; inspect the run")
  end
  local left_open = (m.window_close == "manual" and s.open) or nil
  -- Closing the only block of a tab or floating layer closes it too, and
  -- closing the block alone spares anything the user moved in beside it.
  if not left_open and m.block_id and s.open then
    local _, err = rex.call("block.close", { session_id = SID, block_id = m.block_id })
    if err then fail("close " .. m.name .. ": " .. tostring(err)) end
  end
  m.closed_token, m.closed_result = token(m, s), result_of(s) or "working"
  m.closed = true
  m.left_open = left_open
  save_meta(m)
  closed[#closed + 1] = { name = m.name, state = s.state, parent = parent, left_open = left_open }
end

-- Run the agent's terminal in a background tab or a minimized floating pane.
-- Records each id on m as soon as it exists, so a failure can undo it.
local function launch(m, layout)
  if m.placement == "windows" then
    -- A background tab labeled with the name; focus stays where it is.
    local w, err = rex.call("session.new_window", {
      session_id = SID, focus = false, window_label = m.name, layout = layout,
    })
    if w == nil or not w.window_id then fail("new_window: " .. tostring(err)) end
    m.window_id = w.window_id
    m.block_id = w.block_ids and w.block_ids[1]
    return
  end
  -- A floating pane over the orchestrator's window, minimized at once to a
  -- chip; focus stays where it is.
  local l, err = rex.call("session.new_layer", {
    session_id = SID, window_id = (locate(PANE)), focus = false,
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
        cwd = HOME,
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
-- from an orchestrator that returned or crashed. Never overwrite meta.json.
local function heartbeat(targets)
  local interval
  for _, m in ipairs(targets) do
    if m.watch and not m.watch.detached and not m.closed then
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

local function alert(m, reason)
  local text = m.name .. ": " .. reason
  print(os.date("%H:%M:%S") .. "  " .. text)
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
    local result = result_of(s)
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
    local reason
    if result == "failed" then reason = "worker failed"
    elseif result == "finished" then
      if not opts.detached and now - t.since >= opts.unattended_timeout then
        reason = "finished result not collected"
      end
    elseif result == "attention" then
      if s.kind == "permission" then reason = "permission requested"
      elseif s.kind == "auth" then reason = "sign-in required"
      elseif s.state == "idle" then
        if not exists(m.out) and now - t.since >= opts.idle_timeout then reason = "idle without output" end
      elseif now - t.since >= opts.question_timeout then reason = "waiting for an answer" end
    elseif not result then
      -- A fresh status is progress. Sample the screen occasionally for
      -- quiet programs, including a final check at the stall deadline.
      local sig = signature(s)
      if sig ~= t.signature or not t.sample_at or now >= t.sample_at then
        local lines = screen(m, 12)
        if sig ~= t.signature or lines ~= t.lines or not t.sample_at then
          t.signature, t.lines, t.changed, t.warned = sig, lines, now, nil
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
      alert(m, reason)
    end
    if not opts.detached then
      local id, stamp = (read_file(m.dir .. "/.waiting") or ""):match("^(%S+) (%d+)$")
      if id == m.block_id then t.last_wait = tonumber(stamp) end
      if result or now - t.last_wait < opts.unattended_timeout then
        t.unattended = nil
      elseif not t.unattended and not result then
        t.unattended = true
        alert(m, "no active wait from the orchestrator")
      end
    end
    t.issue = nil
    if s.state ~= "blocked" and s.state ~= "error" then
      t.issue = reason or (t.unattended and "no active wait from the orchestrator")
    end
  end

  local function scan()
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
        any_open = any_open or s.open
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

-- Undo a failed start: close what launch opened, and remove the worktree,
-- its branch and the worker's directory if this start created them.
local function undo_start(m, made_dir)
  if m.block_id then
    rex.call("block.close", { session_id = SID, block_id = m.block_id })
  end
  local wt = m.worktree
  if wt then
    rex.exec({ "git", "-C", wt.repo, "worktree", "remove", "--force", wt.path })
    rex.exec({ "git", "-C", wt.repo, "branch", "-D", wt.branch })
  end
  if made_dir then rex.exec({ "rm", "-rf", m.dir }) end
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
  if not brief_text or trim(brief_text) == "" then
    fail("start needs brief= or brief_file= with the worker's brief")
  end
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
  local old = load_meta(name)
  if old and not old.closed then
    fail("worker " .. name .. " is still tracked; resolve and close it first or pick another name")
  end
  local blocks = rex.call("session.list_blocks", { session_id = SID })
  for _, b in ipairs((blocks and blocks.blocks) or {}) do
    if b.label == name then
      fail("a block labeled " .. name .. " already exists in this session"
        .. ((old and old.left_open) and "; it's the tab or pane that close left open, so close it or pick another name" or ""))
    end
  end

  local dir = RUN .. "/" .. name
  local m = {
    session_id = SID, name = name, cmd = cmd, cwd = cwd, dir = dir, out = dir .. "/out.md", turn = 1,
    watch = watch_options(),
    started_at = os.date("!%Y-%m-%dT%H:%M:%SZ"), placement = placement, window_close = window_close,
  }
  local brief = dir .. "/brief.md"
  local made_dir = not is_dir(dir)

  local ok, err = pcall(function()
    -- Optional git worktree, a sibling of the repository's top level.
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
      m.worktree = { path = path, branch = branch, base = str(A.base), repo = top }
      m.cwd = (prefix ~= "") and (path .. "/" .. prefix:gsub("/$", "")) or path
    end

    run({ "mkdir", "-p", dir })
    run({ "sh", "-c", 'rm -f "$1"/out*.md', "rex-worker", dir })
    -- Spell out the result path, so a worker can read it without a shell.
    write_file(brief, (brief_text:gsub("%${?REX_WORKER_OUT}?", function() return m.out end)))

    -- The agent runs through the user's login shell, which sets PATH, and its
    -- command line is parsed by sh. Rex adds its own REX_* variables.
    local options = {
      command = { "sh", "-c", cmd }, cwd = m.cwd, exit = { on_completion = false },
      env = {
        REX_WORKER_BRIEF = brief, REX_WORKER_OUT = m.out,
        REX_WORKERS_SESSION = SID, REX_WORKERS_RUN = dir .. "/run",
        REX_WORKERS_DEPTH = tostring(DEPTH + 1), REX_WORKERS_SCRIPT = SCRIPT,
        REX_WORKERS_PANE = PANE or false,
        REX_WORKERS_PLACEMENT = placement, REX_WORKERS_WINDOW_CLOSE = window_close,
      },
    }
    launch(m, { block = { flavor = SHELL_FLAVOR, label = name, options = options } })
    save_meta(m)
  end)
  if not ok then
    undo_start(m, made_dir)
    fail(err)
  end

  local watcher, warning
  if m.watch then
    local ready, result = pcall(ensure_watch)
    if ready then watcher = result else warning = tostring(result) end
  end
  emit({
    watchdog_block = watcher, watchdog_error = warning,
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
  local timeout = tonumber(A.timeout or 540) or fail("timeout must be a number of seconds")
  local want_all = truthy(A.all)
  local targets = pick_targets()
  local interval = heartbeat(targets)
  if interval then rex.every(interval, function() heartbeat(targets) end) end

  local idle, blocks = {}, {}
  local finished, settling, queued = false, false, false
  for _, m in ipairs(targets) do blocks[m.block_id] = true end

  -- Recheck after the screen settles, including the file. Done can precede
  -- out.md and the user can answer a prompt before we deliver the snapshot.
  local check
  local function snapshot(settled, deadline)
    local observations, active, ready = {}, 0, 0
    for _, initial in ipairs(targets) do
      local m = read_meta(initial.dir)
      if not m or m.block_id ~= initial.block_id then
        fail("worker " .. initial.name .. " replaced while waiting; inspect the run")
      end
      local s = status(m)
      local res = result_of(s)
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
    session_id = SID, block_id = m.block_id, event = { type = kind, payload = payload },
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

  local result = result_of(s)
  if (result == "finished" or result == "failed") and not collected(m, s) then
    fail("read and acknowledge the result with op=ack before starting another turn")
  end
  local previous
  if text then
    -- A program can react to paste before Enter. Archive the previous
    -- turn first, and restore it on failure unless new output arrived.
    if exists(m.out) ~= s.out_exists then fail("worker output changed; inspect it before replying") end
    if s.out_exists then
      previous = m.dir .. "/out." .. (m.turn or 1) .. ".md"
      assert(os.rename(m.out, previous))
    end
    local ok, err = pcall(input, m, "paste", { text = text })
    if not ok then
      if previous and not exists(m.out) then assert(os.rename(previous, m.out)) end
      fail(err)
    end
    if previous then
      m.turn = (m.turn or 1) + 1
      s.out_exists = false
      answered = token(m, s)
      save_meta(m)
    end
    rex.sleep(0.3)
    press(m, "enter")
  end
  for i, k in ipairs(keys) do
    if i > 1 or text then rex.sleep(0.15) end
    press(m, k)
  end
  m.replied = answered
  save_meta(m)
  emit({ name = m.name, sent = { text = text, keys = (#keys > 0) and array(keys) or nil },
    previous_out = previous })
end

function ops.close()
  local force = truthy(A.force)
  local targets, named = pick_targets()
  local closed, kept = array(), array()
  for _, m in ipairs(targets) do
    if m.closed then
      if named then kept[#kept + 1] = { name = m.name, reason = "already closed" } end
    else
      local s = status(m)
      local active = not force and active_descendant(m)
      if active then
        kept[#kept + 1] = { name = m.name, reason = "active descendant: " .. active }
      elseif not force and not collected(m, s) then
        local result = result_of(s)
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
  local m = worker_arg(op)
  local window, layer = locate(m.block_id)
  if not window then fail("worker is detached or no longer in this session") end
  local show = op == "show"
  if layer.kind == "floating" then
    if not show and #layer.blocks > 1 then fail("refusing to hide other panes in this layer") end
    local _, err = rex.call("session.set_layer_state", {
      session_id = SID, layer_id = layer.layer_id, state = show and "normal" or "minimized",
      focus = false, raise = show,
    })
    if err then fail("set_layer_state: " .. tostring(err)) end
  elseif show then
    local _, err = rex.call("session.focus_block", { session_id = SID, block_id = m.block_id })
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
      local r = report(m, s, result_of(s))
      local window, layer = locate(m.block_id, snapshot)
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
  emit({ run = RUN, session_id = SID, workers = out, pending = pending, watchdog_block = watcher })
end

ops.resume = ops.list

local op = str(A.op) or fail("pass op=start|wait|ack|reply|show|hide|close|list|resume|watchdog")
local fn = ops[op] or fail("unknown op " .. op .. "; use start, wait, ack, reply, show, hide, close, list, resume or watchdog")
fn()
