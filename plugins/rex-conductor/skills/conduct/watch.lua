-- Wait until an agent stops working or the user answers in the inbox, then print
-- what happened, one JSON object per line.
--
--   rex do --all watch.lua blocks=BLOCK,BLOCK inbox=BLOCK seconds=540
--
-- Prints the state of every agent in blocks: working, done, blocked, idle or
-- error, as the agent reports it, plus "starting" (no report yet) and "closed"
-- (the pane is gone). Then prints each inbox item that needs the lead: one with
-- an "answer", with "down" when the page the user was asked to look at stopped
-- loading, or with "resumed" when its agent went back to work, which usually means
-- the user answered in the agent's own tab.
--
-- Leave out blocks when no agent is working, or inbox when there is no pane.
-- Exits 0 when something happened, or 124 when the time runs out.

local SETTLE = 3 -- seconds a state must hold to count

local blocks = {}
for id in tostring(rex.args.blocks or ""):gmatch("[^,%s]+") do blocks[#blocks + 1] = id end
local inbox = rex.args.inbox
local seconds = tonumber(rex.args.seconds)
if (#blocks == 0 and not inbox) or not seconds then
  error("usage: rex do --all watch.lua blocks=BLOCK,BLOCK inbox=BLOCK seconds=540", 0)
end

-- A failed call can mean the pane is gone or that Rex is unreachable, which says
-- nothing about the pane.
local function call(id, method)
  local block = rex.block(id)
  local result = block and block[method](block, {})
  if result then return result end
  local _, err = rex.call("session.list")
  if err ~= nil then
    io.stderr:write("Can't reach Rex: " .. tostring(err) .. "\n")
    rex.stop(1)
  end
end

local function read(id)
  local status = call(id, "program_status")
  if not status then return { block = id, state = "closed" } end
  local main
  for _, record in ipairs(status.records or {}) do
    if record.state == "blocked" then main = record break end
    if not main or (record.id or "") == "" then main = record end
  end
  main = main or { state = "starting" }
  return { block = id, state = main.state, kind = main.kind, msg = main.msg }
end

local function inbox_news()
  if not inbox then return {} end
  local list = call(inbox, "items")
  if not list then return { { inbox = inbox, state = "closed" } } end
  local news = {}
  for _, item in ipairs(list.items) do
    if item.answer then
      news[#news + 1] = { item = item.n, handoff = item.handoff, title = item.title, answer = item.answer }
    elseif item.down then
      news[#news + 1] = { item = item.n, handoff = item.handoff, title = item.title, url = item.url, down = true }
    elseif item.agent and read(item.agent).state == "working" then
      news[#news + 1] = { item = item.n, handoff = item.handoff, title = item.title, resumed = true }
    end
  end
  return news
end

local function finish(code)
  for _, id in ipairs(blocks) do print(rex.json.encode(read(id))) end
  for _, news in ipairs(inbox_news()) do print(rex.json.encode(news)) end
  rex.stop(code)
end

-- An agent can still show its last state for a moment after it gets a message, so
-- look again before believing that anything changed.
local function anything()
  for _, id in ipairs(blocks) do
    local state = read(id).state
    if state ~= "working" and state ~= "starting" then return true end
  end
  return #inbox_news() > 0
end

local checking = false
local function look()
  if checking or not anything() then return end
  checking = true
  rex.after(SETTLE, function()
    checking = false
    if anything() then finish(0) end
  end)
end

rex.on("terminal.program_status_changed", look)
rex.on("terminal.program_status_removed", look)
rex.on("block_closed", look)
rex.on("dylan.conductor.down", look)
rex.on("dylan.conductor.answered", function(ctx) if ctx.block_id == inbox then finish(0) end end)
rex.after(0, look)
rex.after(seconds, function() finish(124) end)
