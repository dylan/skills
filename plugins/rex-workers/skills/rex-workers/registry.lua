-- The storage helper serializes writes, clips completed history and leaves all
-- task policy to the Lua controller. Never hold a transaction across a Rex call.
local M = {}
local function request(op, root, state)
  local result, err = rex.exec({ "python3", "-I", M.helper, M.home, op, root or "-" },
    { stdin = state and rex.json.encode(state) or "" })
  if not result or not result.ok then
    error("catalog: " .. tostring(err or result.stderr), 0)
  end
  return result.stdout
end

function M.runs() return rex.json.decode(request("runs")) end

function M.read(root)
  local db = rex.json.decode(request("get", root))
  if db.new_id then return nil, db.new_id end
  if db.schema ~= 1 then error("unsupported registry schema", 0) end
  local next_id = db.next_id
  db.next_id = nil
  return db, next_id
end

-- A callback may run again when a different operation wins the race.
-- It must only change this snapshot, never launch a worker or send input.
function M.update(root, init, change, action)
  for _ = 1, 16 do
    local db, uid = M.read(root)
    if not db then
      if not init then error("missing run at " .. root, 0) end
      db = init(uid)
      uid = nil
    end
    local result = change(db, uid)
    if request(action or "put", root, db):match("^ok") then
      db.capture, db.replaces = nil, nil
      db.version = db.version + 1
      return db, result
    end
  end
  error("run is busy, inspect again", 0)
end

return M
