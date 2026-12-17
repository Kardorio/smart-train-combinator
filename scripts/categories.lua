-- Smart Train Combinator - custom categories.
--
-- A category groups interchangeable goods (its members) under one station name:
-- providers ship any mix of members, requesters accept whatever arrives.
--
-- storage.categories: id -> { id, force, name, icon = { type, name }, kind,
-- members = { item or fluid names } }.
-- The id is internal and stable; the ICON is what players see and what station
-- names carry, so it must be unique per force.

local TEMP = require("scripts.constants").TEMP

local CAT = {}

-- Fixed marker put before the category icon, so "[marker][item=coal]" can never
-- collide with the plain coal station "[item=coal]".
CAT.MARKER = "[virtual-signal=stc2-category]"

-- SignalID.type -> rich-text / sprite prefix. A nil type means "item".
local PREFIX = { virtual = "virtual-signal" }
local function prefix(sig) return PREFIX[sig.type or "item"] or (sig.type or "item") end

function CAT.ensure()
  storage.categories       = storage.categories or {}
  storage.next_category_id = storage.next_category_id or 1
  storage.cat_edit         = storage.cat_edit or {}  -- player_index -> editor context
end

function CAT.get(id)
  local c = id and storage.categories and storage.categories[id]
  return c
end

function CAT.same_icon(a, b)
  return a and b and (a.type or "item") == (b.type or "item") and a.name == b.name
end

-- The icon may name a prototype a later mod set removed: never emit it then.
function CAT.sprite(id)
  local c = CAT.get(id)
  if not (c and c.icon and c.icon.name) then return nil end
  local path = prefix(c.icon) .. "/" .. c.icon.name
  if helpers.is_valid_sprite_path(path) then return path end
end

-- Station-name segment of a category: marker + its icon. nil if unusable.
function CAT.tag(id)
  local c = CAT.get(id)
  if not (c and CAT.sprite(id)) then return nil end
  return CAT.MARKER .. "[" .. prefix(c.icon) .. "=" .. c.icon.name .. "]"
end

-- Categories of a force, optionally of one kind, sorted by name then id.
function CAT.list(force_index, kind)
  local out = {}
  for _, c in pairs(storage.categories or {}) do
    if c.force == force_index and (kind == nil or c.kind == kind) then out[#out + 1] = c end
  end
  table.sort(out, function(a, b)
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
  end)
  return out
end

-- The marker itself would make "[marker][marker]": ambiguous and pointless.
local function usable_icon(icon)
  return icon and icon.name and not (icon.type == "virtual" and icon.name == "stc2-category")
end

function CAT.find_by_icon(force_index, icon)
  for _, c in pairs(storage.categories or {}) do
    if c.force == force_index and CAT.same_icon(c.icon, icon) then return c end
  end
end

-- Distinct member names the current mod set still knows, in their given order.
function CAT.clean_members(kind, list)
  local out, seen = {}, {}
  local protos = (kind == "fluid") and prototypes.fluid or prototypes.item
  for _, n in pairs(list or {}) do
    if type(n) == "string" and protos[n] and not seen[n] then
      seen[n] = true
      out[#out + 1] = n
    end
  end
  return out
end

-- Members of a category that still exist (a mod removed since is skipped).
function CAT.members(id)
  local c = CAT.get(id)
  if not c then return {} end
  return CAT.clean_members(c.kind, c.members)
end

function CAT.has_member(id, name)
  local c = CAT.get(id)
  for _, n in pairs(c and c.members or {}) do
    if n == name then return true end
  end
  return false
end

-- Returns the new id, or nil and a locale key for the error.
function CAT.create(force_index, name, icon, kind, members)
  CAT.ensure()
  if not usable_icon(icon) then return nil, "stc2-gui.cat-err-icon" end
  if CAT.find_by_icon(force_index, icon) then return nil, "stc2-gui.cat-err-dup" end
  members = CAT.clean_members(kind, members)
  if #members == 0 then return nil, "stc2-gui.cat-err-members" end
  local id = storage.next_category_id
  storage.next_category_id = id + 1
  storage.categories[id] = { id = id, force = force_index, name = name or "",
                             icon = { type = icon.type or "item", name = icon.name }, kind = kind,
                             members = members }
  return id
end

-- Returns true, or nil and a locale key for the error.
function CAT.update(id, name, icon, members)
  local c = CAT.get(id)
  if not c then return nil, "stc2-gui.cat-err-gone" end
  if not usable_icon(icon) then return nil, "stc2-gui.cat-err-icon" end
  local other = CAT.find_by_icon(c.force, icon)
  if other and other.id ~= id then return nil, "stc2-gui.cat-err-dup" end
  members = CAT.clean_members(c.kind, members)
  if #members == 0 then return nil, "stc2-gui.cat-err-members" end
  c.name = name or ""
  c.icon = { type = icon.type or "item", name = icon.name }
  c.members = members
  return true
end

-- Modules and typed probes still pointing at a deleted category fall back to
-- "no category"; they are cleared here so a later id can never be confused.
function CAT.delete(id)
  if not CAT.get(id) then return end
  storage.categories[id] = nil
  -- A module keeps its category mode, now without a category: it waits for
  -- another one rather than silently going back to a good it no longer has.
  for _, states in pairs({ storage.mains or {}, storage.ghost_mains or {} }) do
    for _, st in pairs(states) do
      if st.category == id then st.category = nil end
      if st.active_category == id then st.active_category = nil end
    end
  end
  for _, r in pairs(storage.typed or {}) do
    if r.category == id then r.category = nil end
  end
end

-- Stops whose name carries the category: those renamed by an icon change.
function CAT.stop_count(id)
  local n = 0
  for _, st in pairs(storage.mains or {}) do
    local uses = st.category == id
    if not uses and st.typed_probes then
      for _, p in pairs(st.typed_probes) do
        local r = p.valid and storage.typed[p.unit_number]
        if r and r.category == id then uses = true break end
      end
    end
    if uses then n = n + #(st.stops or {}) end
  end
  return n
end

-- Blueprints and copy-paste carry the category by value (ids mean nothing in
-- another save), and resolve it back by icon, creating it when absent.
function CAT.snapshot(id)
  local c = CAT.get(id)
  if not c then return nil end
  local members = {}
  for i, n in pairs(c.members or {}) do members[i] = n end
  return { name = c.name, icon = { type = c.icon.type, name = c.icon.name }, kind = c.kind,
           members = members }
end

-- An existing category keeps its own members: the blueprint does not edit it.
function CAT.resolve(force_index, def)
  if type(def) ~= "table" or type(def.icon) ~= "table" or not def.icon.name then return nil end
  CAT.ensure()
  local c = CAT.find_by_icon(force_index, def.icon)
  if c then return (c.kind == def.kind) and c.id or nil end
  return (CAT.create(force_index, def.name, def.icon, def.kind, def.members))
end

-- Categories created before members existed get the goods their providers
-- tracked, so a save made during development keeps working.
function CAT.migrate()
  for id, c in pairs(storage.categories or {}) do
    if c.members == nil then
      c.members = {}
      for _, st in pairs(storage.mains or {}) do
        if st.category == id and st.icon and not CAT.has_member(id, st.icon) then
          c.members[#c.members + 1] = st.icon
        end
      end
    end
  end
end

-- Typed-probe pin as carried by blueprints, ghosts, copy and clone: a category
-- travels by value (see CAT.snapshot), a good by name.
function CAT.typed_out(r)
  if not r then return nil end
  if CAT.get(r.category) then return { category_def = CAT.snapshot(r.category), fluid = r.fluid } end
  if r.name then return { name = r.name, quality = r.quality, fluid = r.fluid, temperature = r.temperature } end
end

function CAT.typed_in(r, force_index)
  if type(r) ~= "table" then return {} end
  if r.category_def then
    local id = CAT.resolve(force_index, r.category_def)
    return id and { category = id, fluid = r.fluid } or {}
  end
  return r.name and { name = r.name, quality = r.quality, fluid = r.fluid,
                      temperature = r.fluid and TEMP.parse(r.temperature) or nil } or {}
end

return CAT
