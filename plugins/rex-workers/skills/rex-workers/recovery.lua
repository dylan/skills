-- Task and attempt transitions. No Rex calls, clocks or storage here.
-- The caller commits the whole new snapshot or discards it on any error.
local M = {}

local function require_state(ok, message)
  if not ok then error(message, 0) end
  return ok
end

function M.new(id, project, owner)
  return { schema = 1, version = 0, id = id, project = project, owner = owner,
           epoch = 1, tasks = {}, attempts = {} }
end

function M.find(records, id)
  for _, r in ipairs(records) do if r.id == id then return r end end
end

function M.claim(db, owner, epoch, reason)
  require_state(epoch == db.epoch, "stale epoch, inspect the run")
  require_state(reason and reason:find("%S"), "claim needs reason=")
  db.owner, db.epoch, db.claim_reason = owner, epoch + 1, reason
end

function M.authorize(db, owner, epoch, parent)
  require_state(owner == db.owner or
    (parent and parent.block_id == owner and parent.epoch == db.epoch and not parent.closed),
    "different owner, inspect and claim the run before acting")
  -- The initial pane can use the short form until the first explicit claim.
  require_state((epoch or 1) == db.epoch, "stale or missing epoch, inspect the run")
end

local function new_task(db, scope, brief, parent, evidence)
  local t = { id = "T" .. (#db.tasks + 1), scope = scope, brief = brief,
              parent = parent, status = "open", evidence = evidence }
  table.insert(db.tasks, t)
  return t
end

local function task(db, id)
  return require_state(M.find(db.tasks, id), "unknown task " .. tostring(id))
end

local function children_done(db, id, success)
  for _, child in ipairs(db.tasks) do
    if child.parent == id then
      require_state(child.status ~= "open", "open child " .. child.id)
      require_state(not success or child.status == "resolved", "unsuccessful child " .. child.id)
    end
  end
end

function M.reserve(db, root, scope, parent, spec, brief, existing)
  if parent then
    require_state(not parent.closed and not parent.intent and
                  not (parent.receipt and parent.receipt.disposition == "resolved") and
                  task(db, parent.task).status == "open",
                  "parent is closed or busy")
  end
  for _, a in ipairs(db.attempts) do
    if not a.closed then
      require_state(a.scope ~= scope or a.name ~= spec.name, "worker still tracked: " .. spec.name)
      require_state(not existing or a.task ~= existing, "task has an outstanding attempt")
    end
  end
  local t = existing and task(db, existing) or new_task(db, scope, brief, parent and parent.task)
  if existing and not parent then t.scope = scope end
  require_state(t.scope == scope and t.status == "open", "task is closed or outside this scope")
  local number = #db.attempts + 1
  local m = {}
  for k, v in pairs(spec) do m[k] = v end
  m.scope, m.id, m.task, m.epoch, m.rev = scope, "A" .. number, t.id, db.epoch, 1
  m.dir = root .. "/attempts/" .. db.id .. "-" .. m.id
  m.out = m.dir .. "/out.md"
  m.intent = { kind = "start", phase = "reserved", key = db.id .. "-" .. m.id }
  t.latest = m.id
  table.insert(db.attempts, m)
  return m
end

-- Check a particular attempt on each retry. Unrelated writers may have won the
-- snapshot race, but a change to this attempt invalidates the caller's evidence.
function M.edit(db, observed)
  local m = M.find(db.attempts, observed.id)
  require_state(m and not m.closed and m.rev == observed.rev, "attempt changed, inspect the run")
  m.rev = m.rev + 1
  return m
end

function M.begin(db, observed, intent)
  local m = M.edit(db, observed)
  require_state(not m.intent, "outstanding operation, inspect and reconcile it first")
  if intent.kind == "close" then
    if not intent.force and m.receipt and m.receipt.disposition == "resolved" then
      children_done(db, m.task, true)
    end
    for _, child in ipairs(db.attempts) do
      require_state(child.scope ~= m.dir .. "/run" or child.closed, "active child " .. child.name)
    end
  end
  m.intent = intent
  return m
end

function M.resolve(db, id, outcome, reason, scope)
  local t = task(db, id)
  require_state(not scope or t.scope == scope, "task outside this scope")
  require_state(reason and reason:find("%S"), "resolve needs reason=")
  require_state(outcome == "resolved" or outcome == "failed" or outcome == "cancelled",
                "outcome must be resolved, failed or cancelled")
  if t.status == outcome and t.reason == reason then return t end
  require_state(t.status == "open", "task already decided")
  children_done(db, id, outcome == "resolved")
  local latest = M.find(db.attempts, t.latest)
  require_state(not latest or latest.closed, "collect and close the attempt first")
  t.status, t.reason = outcome, reason
  return t
end

function M.collect(db, observed, id, result, evidence, disposition, followup)
  local m = M.edit(db, observed)
  require_state(not m.intent, "outstanding operation, inspect and reconcile it first")
  local t = task(db, m.task)
  local current = m.receipt
  if current and current.token == id and (current.disposition or not disposition) then
    require_state(not disposition or (disposition == current.disposition and followup == current.followup),
                  "conflicting disposition for this revision")
    return m
  end
  local r = { token = id, result = result, evidence = evidence, disposition = disposition }
  if disposition == "followup" then
    require_state(followup and followup:find("%S"), "followup needs a description")
    r.followup = followup
    r.child = new_task(db, m.scope, followup, t.id, evidence).id
    local child = task(db, r.child)
    child.source_attempt, child.source_revision = m.id, id
  elseif disposition == "resolved" then
    require_state(result == "finished", "cannot accept a failed attempt as successful")
    children_done(db, t.id, true)
  else
    require_state(not disposition, "disposition must be resolved or followup")
  end
  require_state(not followup or r.child, "followup requires disposition=followup")
  if current and current.token ~= id then
    m.history = m.history or {}
    table.insert(m.history, current)
  end
  m.receipt = r
  t.evidence = evidence or t.evidence
  return m
end

function M.finish(m, db)
  local op = m.intent
  require_state(op and op.kind == "close", "missing close intent")
  m.closed, m.closed_token, m.closed_result = true, op.token, op.result
  m.left_open, m.intent = op.left_open, nil
  if not op.force and m.receipt and m.receipt.disposition == "resolved"
      and m.receipt.token == op.token then
    M.resolve(db, m.task, "resolved", "Accepted " .. m.id)
  end
  return m
end

-- One observation has the same meaning in list, wait, watch and close.
function M.observe(m, s)
  local signature = table.concat({ s.state or "", s.kind or "", s.record or "",
    s.updated_at or "", tostring(s.exit_code or "") }, "|")
  local id = (m.block_id or m.id) .. "|" .. (m.turn or 1) .. "|" .. signature ..
             "|" .. (s.digest or "no-out")
  local result
  if m.closed then
    result, id = m.closed_result, m.closed_token
  elseif m.intent or s.oversize then
    result = "attention"
  elseif s.state == "done" then
    result = s.out_exists and "finished" or (s.exit_code ~= nil and "failed" or "attention")
  elseif s.state == "blocked" or s.state == "idle" then result = "attention"
  elseif s.state == "error" or s.state == "closed" then result = "failed"
  elseif s.state == "exited" then
    result = s.exit_code == 0 and s.out_exists and "finished" or "failed"
  end
  local collected = not m.intent and not s.oversize and m.receipt ~= nil and m.receipt.token == id
  return { token = id, result = result, collected = collected, signature = signature,
           pending = not m.closed and not collected }
end

local INLINE_BRIEF_MAX = 240
local SUMMARY_MAX_BYTES = 120

local function trim_text(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function utf8_truncate(s, limit)
  if #s <= limit then return s end
  local cut = math.max(0, limit - 3)
  while cut > 0 do
    local b = s:byte(cut + 1)
    if not b or b < 0x80 or b >= 0xC0 then break end
    cut = cut - 1
  end
  if cut > 0 then
    local lead = s:byte(cut)
    local seq_len = lead < 0x80 and 1 or lead >= 0xF0 and 4 or lead >= 0xE0 and 3 or lead >= 0xC0 and 2 or 1
    if seq_len > 1 then
      -- Count complete sequence length at cut; back out incomplete trailing UTF-8 char.
      local start = cut
      while start > 1 and s:byte(start) >= 0x80 and s:byte(start) < 0xC0 do start = start - 1 end
      local first = s:byte(start)
      local need = first < 0x80 and 1 or first >= 0xF0 and 4 or first >= 0xE0 and 3 or first >= 0xC0 and 2 or 1
      if (cut - start + 1) < need then cut = start - 1 end
    end
  end
  return s:sub(1, math.max(0, cut)) .. "..."
end

local function summarize_brief(text)
  for line in ((text or "") .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    local cleaned = trim_text(line:gsub("^#+%s*", ""))
    if cleaned ~= "" then
      return utf8_truncate(cleaned, SUMMARY_MAX_BYTES)
    end
  end
  return ""
end

function M.summary(db, scope, opts)
  local full_brief = opts and opts.full_brief
  local tasks, open, uncertain, cleanup = {}, {}, {}, {}
  local complete = #db.tasks > 0 and not scope
  local children, latest = {}, {}
  for _, t in ipairs(db.tasks) do
    if t.parent and t.status == "open" then children[t.parent] = true end
  end
  for _, m in ipairs(db.attempts) do
    if not scope or m.scope == scope then
      latest[m.task] = m
      if not m.closed then
        complete = false
        table.insert(cleanup, m.id)
        if m.intent then
          table.insert(uncertain, { attempt = m.id, rev = m.rev, task = m.task, kind = m.intent.kind,
            phase = m.intent.phase, name = m.name, session_id = m.session_id, block_id = m.block_id,
            worktree = m.worktree, scope = m.scope })
        end
      end
    end
  end
  for _, t in ipairs(db.tasks) do
    if not scope or t.scope == scope then
      local row = {}
      for k, v in pairs(t) do row[k] = v end
      local raw_brief = t.brief or ""
      row.brief_bytes = #raw_brief
      row.brief_summary = summarize_brief(raw_brief)
      if not full_brief and #raw_brief > INLINE_BRIEF_MAX then
        row.brief = nil
      end
      local m = latest[t.id]
      if t.status ~= "resolved" then complete = false end
      if t.status == "open" then
        table.insert(open, t.id)
        row.next_action = m and m.intent and "inspect operation" or
          m and not m.closed and "inspect worker" or children[t.id] and "resolve children" or
          m and "decide or retry" or "assign or handle directly"
      end
      if m then
        row.block_id, row.attempt_scope = m.block_id, m.scope
        row.worker, row.session_id, row.worktree = m.name, m.session_id, m.worktree
        if m.dir then row.brief_file = m.dir .. "/brief.md" end
      end
      table.insert(tasks, row)
    end
  end
  return { tasks = tasks, open_tasks = open, uncertain = uncertain, cleanup = cleanup,
           complete = complete, epoch = db.epoch, owner = db.owner, run_id = db.id }
end

return M
