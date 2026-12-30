-- Managed by rex-conductor. Your changes are replaced when the skill updates.
--
-- The inbox pane for a /conduct run. It shows what needs the user and keeps each
-- item until the lead settles it. Items are also saved to a file, so closing the
-- pane loses nothing.

local Inbox = rex.block_type({
  name = "dylan.conductor.inbox",
  title = "Inbox",
  options = { file = "string", lead = "string", run = "string?" },
})

Inbox.events.answered = { item = "integer", answer = "string" }
Inbox.events.down = { item = "integer" }

local REPLY = "Write a reply"
local COLORS = { question = "yellow", problem = "red", review = "green" }

local bold = rex.tui.style({ bold = true })
local dim = rex.tui.style({ dim = true })

local function find(b, n)
  for i, item in ipairs(b.state.items) do
    if item.n == n then return item, i end
  end
end

local function save(b)
  local text = rex.json.encode({ next = b.state.next, items = rex.json.array(b.state.items) }, { indent = true })
  local ok, err = rex.fs.write(b.options.file, text)
  if not ok then b.notice = "Can't save the inbox: " .. tostring(err) end
  b:redraw()
end

local function choices(item)
  local list = {}
  for _, choice in ipairs(item.choices or {}) do list[#list + 1] = choice end
  list[#list + 1] = REPLY
  return list
end

-- Whether a page the user is asked to look at is really there. A command holds up
-- the whole pane, so give it a second. Code 28 is a page that's slow, not missing.
local function is_up(url)
  local code = rex.exec({ "curl", "-sfkL", "-m", "1", "-o", "/dev/null", "--url", url }).code
  return code == 0 or code == 28
end

local function check_pages(b)
  for _, item in ipairs(b.state.items) do
    local down = item.url and not item.answer and not is_up(item.url) or nil
    if down ~= item.down then
      item.down = down
      if down then b:emit("down", { item = item.n }) else item.told = nil end
      save(b)
    end
  end
end

-- Waking the lead. While it's working, in a turn or in a wait, it finds the news
-- itself. Once its turn is over nothing reaches it, so type a line into its prompt.

local function states(block)
  local status = rex.block(block):program_status({})
  local found = {}
  for _, record in ipairs(status and status.records or {}) do found[record.state] = true end
  return found
end

local function wake(b)
  local news, items = {}, {}
  for _, item in ipairs(b.state.items) do
    local text = item.answer and "item " .. item.n .. " is answered"
      or item.down and "the page for item " .. item.n .. " is down"
      or item.agent and states(item.agent).working and "the agent for item " .. item.n .. " is working again"
    if text and text ~= item.told then news[#news + 1], items[#items + 1] = text, item end
  end

  -- When a wait ends, the lead's next turn takes a moment to start, so its turn
  -- must look over twice in a row. A blocked lead is showing a prompt that Enter
  -- would answer.
  local state = states(b.options.lead)
  local over = #news > 0 and next(state) and not state.working and not state.blocked
  local before = b.over
  b.over = over
  if not (over and before) then return end

  -- Don't send what the user has half written. An agent's own hint can put one
  -- letter under the cursor, so look for two characters.
  local lead = rex.block(b.options.lead)
  local screen = lead:format({ area = { to = "cursor" } })
  if screen.content:match("[^\n]*$"):find("%w.") then
    b.notice = "Send or clear your message to the lead."
    return b:redraw()
  end

  -- Leave the answer out, because the lead would read it as something the user
  -- said in the conversation.
  lead:input({ parts = { { paste = "Inbox: " .. table.concat(news, ", ") .. "." }, { key = "enter" } } })
  for i, item in ipairs(items) do item.told = news[i] end
  b.notice = nil
  save(b)
end

function Inbox:create()
  self.state.items, self.state.next = {}, 1
  local text = rex.fs.read(self.options.file)
  if text then
    local saved = assert(rex.json.decode(text), "Can't read " .. self.options.file)
    self.state.items, self.state.next = saved.items, saved.next
  end
  self:every(60, function() self:redraw() end)
  self:every(3, function() wake(self) end)
  self:every(10, function() check_pages(self) end)
end

-- What the lead calls. There is no method for answering, because only the user answers.

Inbox.methods.add = {
  description = "Add an item that needs the user. Returns its number. kind is question, problem or review. pick is the number of the choice you suggest. A review needs steps, plus url or where.",
  args = {
    handoff = "string", kind = "string", title = "string", body = "string?",
    url = "string?", where = "string?", steps = "array?",
    choices = "array?", pick = "integer?", tab = "string?", agent = "string?",
  },
  run = function(b, args)
    if not COLORS[args.kind] then error("kind must be question, problem or review", 0) end
    if args.kind == "review" and not (args.steps and args.steps[1] and (args.url or args.where)) then
      error("A review needs steps (what to do and what they should see) and url, or where if it isn't a web page. If there's nothing to see, don't ask: check it yourself and commit it.", 0)
    end
    if args.url and not is_up(args.url) then
      error(args.url .. " doesn't load, so the user can't look at it. Get it running in its own pane, then add the item.", 0)
    end
    local n = b.state.next
    b.state.next = n + 1
    table.insert(b.state.items, {
      n = n,
      added = os.time(),
      handoff = args.handoff,
      kind = args.kind,
      title = args.title,
      body = args.body,
      url = args.url,
      where = args.where,
      steps = args.steps,
      choices = args.choices,
      pick = args.pick,
      tab = args.tab,
      agent = args.agent,
    })
    save(b)
    return { item = n }
  end,
}

Inbox.methods.items = {
  description = "List the items, with the user's answers.",
  run = function(b)
    check_pages(b)
    return { items = rex.json.array(b.state.items) }
  end,
}

Inbox.methods.settle = {
  description = "Remove an item once it has been dealt with.",
  args = { item = "integer" },
  run = function(b, args)
    local item, i = find(b, args.item)
    if not item then return { settled = false } end
    table.remove(b.state.items, i)
    local draft = b.drafts and b.drafts[args.item]
    if draft and draft.text ~= "" and not item.answer then
      b.notice = "Item " .. args.item .. " was settled. Reply not sent."
    end
    if b.at == args.item then b.at, b.choice = nil, nil end
    save(b)
    return { settled = true, left = #b.state.items }
  end,
}

-- One item is always open. The user picks a choice first and sends it second, so
-- one stray key or click can't approve anything.

-- Items that hold up an agent come first, then reviews.
local function waiting(b)
  local list = {}
  for _, reviews in ipairs({ false, true }) do
    for _, item in ipairs(b.state.items) do
      if not item.answer and (item.kind == "review") == reviews then list[#list + 1] = item end
    end
  end
  return list
end

local function current(b)
  local item = b.at and find(b, b.at)
  return item or waiting(b)[1]
end

local function open(b, item, choice)
  b.drafts = b.drafts or {}
  b.drafts[item.n] = b.drafts[item.n] or rex.tui.field({})
  b.reply = b.drafts[item.n]
  b.at, b.choice, b.follow, b.notice = item.n, choice, true, nil
end

local function typing(b) return b.choice and b.choice == #choices(current(b)) end

local function send(b)
  local item = current(b)
  local answer = typing(b) and b.reply.text or choices(item)[b.choice]
  if not answer:find("%S") then return end
  item.answer, item.down = answer, nil
  b.at, b.choice = nil, nil
  save(b)
  b:emit("answered", { item = item.n, answer = answer })
end

-- The app focuses a pane when it's clicked, which would switch straight back to
-- this tab, so wait until that's done.
local function open_tab(b, item)
  b:after(0.25, function()
    local ok = item.tab and rex.session.focus_window({ window_id = item.tab })
    b.notice = not ok and "This item has no open tab in this session." or nil
    b:redraw()
  end)
end

-- Plugins don't have rex on their PATH, but this one runs inside rex, so use the
-- program that started the shell.
local function open_page(b, item)
  if not item.url then return end
  local result = rex.exec({ "sh", "-c", 'exec "$(ps -o comm= -p $PPID)" open "$0"', item.url }, { env = { REX_BLOCK = b.id } })
  b.notice = not result.ok and "Couldn't open your browser." or nil
  b:redraw()
end

local function move(b, by)
  local item = current(b)
  if not item then return end
  if b.choice then return open(b, item, math.max(1, math.min(#choices(item), b.choice + by))) end
  local list = waiting(b)
  for i, each in ipairs(list) do
    if each.n == item.n then return open(b, list[math.max(1, math.min(#list, i + by))]) end
  end
end

local function scroll(b, by) b.top, b.follow = b.top + by, false end

function Inbox.keys:up() move(self, -1) end
function Inbox.keys:down() move(self, 1) end
function Inbox.keys:pageup() scroll(self, -10) end
function Inbox.keys:pagedown() scroll(self, 10) end
function Inbox.keys:escape() self.choice, self.notice = nil, nil end

function Inbox.keys:enter()
  local item = current(self)
  if not item then return end
  if self.choice then send(self) else open(self, item, item.pick or 1) end
end

-- Every other key. This isn't self:input, because that blocks the lead's calls
-- for as long as a reply is being written.
function Inbox:key(ev)
  local item = current(self)
  if not item then return end
  if typing(self) then self.reply:key(ev)
  elseif ev.key == "o" then open_tab(self, item)
  elseif ev.key == "v" then open_page(self, item) end
end

Inbox.on.paste = function(b, ev)
  if typing(b) then b.reply:insert((ev.text:gsub("%s+", " "))) end
end

-- A click counts when the button is let go on the row where it was pressed.
Inbox.on.mouse = function(b, ev)
  if ev.kind == "wheel" then
    scroll(b, ev.dy * 3)
  elseif ev.kind == "press" then
    b.pressed = ev.button == "left" and ev.y
  elseif ev.kind == "release" then
    if ev.y == b.pressed and b.clicks[ev.y] then b.clicks[ev.y]() end
    b.pressed = nil
  end
  b:redraw()
end

-- Drawing.

local function wrap(text, width)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local parts = line == "" and { "" } or rex.text.wrap(line, width)
    for _, part in ipairs(parts) do lines[#lines + 1] = part end
  end
  return lines
end

local function age(item)
  local minutes = math.floor((os.time() - item.added) / 60)
  if minutes < 1 then return "now" end
  if minutes < 60 then return minutes .. "m" end
  return math.floor(minutes / 60) .. "h"
end

-- Every row between the header and the hints. A row has the text to print, and may
-- have text for the right edge, a bar color, and what a click on it does.
local function rows(b, width)
  local list, from, to = {}, 1, 1
  local item, answered = current(b), {}
  local function row(text, more)
    local new = more or {}
    new.text = text
    list[#list + 1] = new
  end

  for _, each in ipairs(waiting(b)) do
    local is_open, color = each.n == item.n, COLORS[each.kind]
    local tint = rex.tui.style({ fg = color, bold = is_open })
    local bar = is_open and tint
    local function click() open(b, each) end
    if is_open then from = #list + 1 end
    row(dim(each.n .. "  " .. each.handoff), { bar = bar, right = { tint(each.kind), dim("  " .. age(each) .. "  ") }, click = click })
    for _, line in ipairs(wrap(each.title, width)) do row(is_open and bold(line) or line, { bar = bar, click = click }) end

    if is_open then
      row("", { bar = bar })
      if each.body then
        for _, line in ipairs(wrap(each.body, width)) do row(line, { bar = bar }) end
        row("", { bar = bar })
      end
      if each.url then
        local link = rex.text.truncate("↗ " .. each.url:gsub("^https?://", ""), width - 3)
        row({ each.down and dim(link) or link, dim("  v") }, { bar = bar, click = function() open_page(b, each) end })
        if each.down then row(rex.tui.style({ fg = "red" })("  Not running. The lead is restarting it."), { bar = bar }) end
      end
      for _, line in ipairs(each.where and wrap(each.where, width) or {}) do row(line, { bar = bar }) end
      if each.tab then
        row({ "↗ Open its tab", dim("  o") }, { bar = bar, click = function() open_tab(b, each) end })
        row("", { bar = bar })
      end
      for i, step in ipairs(each.steps or {}) do
        for j, line in ipairs(wrap(step, width - 3)) do row((j == 1 and i .. ". " or "   ") .. line, { bar = bar }) end
      end
      if each.steps then row("", { bar = bar }) end
      for i, choice in ipairs(choices(each)) do
        local chosen, note = i == b.choice, i == each.pick and "  suggested" or ""
        for j, line in ipairs(wrap(choice, width - 2 - #note)) do
          local text = (j > 1 and "  " or chosen and "● " or "○ ") .. line
          row({ chosen and tint(text) or text, dim(j == 1 and note or "") }, { bar = bar, click = function() open(b, each, i) end })
        end
      end
      if typing(b) then row("", { bar = bar, field = true }) end
      if b.choice then
        row("", { bar = bar })
        row(rex.tui.style({ fg = "black", bg = color, bold = true })("  Send  "), { bar = bar, click = function() send(b) end })
      end
      to = #list
    end
    row("")
  end

  for _, each in ipairs(b.state.items) do
    if each.answer then answered[#answered + 1] = each end
  end
  if #answered > 0 then row(dim("With the lead")) end
  for _, each in ipairs(answered) do
    row(dim(rex.text.truncate("✓ " .. each.n .. "  " .. each.handoff .. ": " .. each.answer, width)))
  end
  return list, from, to
end

function Inbox:draw(f)
  local width, view = f.width - 4, math.max(1, f.height - 4)
  local count = #waiting(self)
  f:print(3, 1, bold(count == 0 and "Nothing needs you" or count == 1 and "1 needs you" or count .. " need you"))
  f:print_right(1, dim((self.options.run or "") .. "  "))

  local list, from, to = rows(self, width)
  self.top = self.top or 0
  if self.follow ~= false then
    -- Keep the open item in view, or the end of it once the user is choosing.
    if self.choice then from = math.max(from, to - view + 1) end
    self.top = math.min(math.max(self.top, to - view), from - 1)
  end
  self.top = math.max(0, math.min(self.top, #list - view))

  self.clicks = {}
  for i = 1, math.min(view, #list - self.top) do
    local row, y = list[self.top + i], i + 2
    self.clicks[y] = row.click
    if row.bar then f:print(1, y, row.bar("▌")) end
    f:print(3, y, unpack(type(row.text) == "table" and row.text or { row.text }))
    if row.right then f:print_right(y, unpack(row.right)) end
    if row.field then
      local _, rest = f:row(y):cut_left(4)
      rest:field(self.reply)
    end
  end

  local _, bottom = f:row(f.height):cut_left(2)
  if self.notice then
    bottom:print(1, 1, rex.tui.style({ fg = "yellow" })(self.notice))
  elseif self.choice then
    bottom:hints({ { key = "enter", label = "send" }, { key = "↑↓", label = "choose" }, { key = "esc", label = "back" } })
  elseif count > 0 then
    bottom:hints({ { key = "enter", label = "answer" }, { key = "↑↓", label = "move" } })
  end
  if #list - self.top > view then f:print_right(f.height - 1, dim("↓ more  ")) end
end
