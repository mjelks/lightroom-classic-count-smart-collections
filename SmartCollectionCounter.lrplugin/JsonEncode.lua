-- Minimal JSON encoder (the Lightroom SDK has none).
--
-- A plain Lua sequence encodes as an array. A table with string keys encodes as
-- an object with its keys sorted, so the output is stable between runs. Tables
-- made with JsonEncode.object() always encode as objects, even when empty
-- (an empty plain table encodes as []).

local JsonEncode = {}

local OBJECT_MT = {}

function JsonEncode.object(t)
  return setmetatable(t or {}, OBJECT_MT)
end

local ESCAPES = {
  ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
  ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function encodeString(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return ESCAPES[c] or string.format('\\u%04x', c:byte())
  end) .. '"'
end

local function isArray(t)
  if getmetatable(t) == OBJECT_MT then return false end
  local n = 0
  for k in pairs(t) do
    if type(k) ~= 'number' or k < 1 or k % 1 ~= 0 then return false end
    n = n + 1
  end
  return n == #t
end

local encodeValue

local function encodeTable(t)
  local parts = {}
  if isArray(t) then
    for i = 1, #t do
      parts[i] = encodeValue(t[i])
    end
    return '[' .. table.concat(parts, ',') .. ']'
  end

  local keys = {}
  for k in pairs(t) do
    table.insert(keys, tostring(k))
  end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local v = t[k]
    if v == nil then v = t[tonumber(k)] end
    table.insert(parts, encodeString(k) .. ':' .. encodeValue(v))
  end
  return '{' .. table.concat(parts, ',') .. '}'
end

encodeValue = function(v)
  local kind = type(v)
  if kind == 'table' then
    return encodeTable(v)
  elseif kind == 'string' then
    return encodeString(v)
  elseif kind == 'number' then
    if v ~= v or v == math.huge or v == -math.huge then return 'null' end
    if v % 1 == 0 then return string.format('%d', v) end
    return string.format('%.14g', v)
  elseif kind == 'boolean' then
    return tostring(v)
  end
  return 'null'
end

JsonEncode.encode = encodeValue

return JsonEncode
