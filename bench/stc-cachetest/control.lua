-- Rewires the benchmark's first single-resource item unloading bay and checks
-- that its main follows. On an unloading stop, L = 1 only while the cached
-- buffer list holds room for a wagon, so every step depends on the wire cache.
-- The bay is frozen first (inserters removed, chests emptied) so that L depends
-- on the wiring alone.
local W = defines.wire_connector_id

local function bay() return remote.call("stc-bench", "test_bay") end
local function wagon_y(b) return b.y_stop - 3 - 7 end
local function one(s, name, pos) return s.find_entities_filtered({ name = name, position = pos, radius = 0.6 })[1] end
local function red(e) return e.get_wire_connector(W.circuit_red, true) end
local function probe_in(b)
  return one(b.stop.surface, "stc2-buffer-probe", { b.bx + 13.5, wagon_y(b) }).get_wire_connector(W.combinator_input_red, true)
end
local function chest1(b) return one(b.stop.surface, "steel-chest", { b.bx + 2.5, wagon_y(b) - 2.5 }) end

local function check(tag, want)
  local got = bay().stop.trains_limit
  log("CACHETEST " .. tag .. " limit=" .. got .. " want=" .. want .. ((got == want) and " OK" or " FAIL"))
end

local steps = {
  [300] = function()
    local b = bay()
    local s, wy = b.stop.surface, wagon_y(b)
    local area = { { b.bx + 1, wy - 3.5 }, { b.bx + 5, wy + 3.5 } }
    for _, i in pairs(s.find_entities_filtered({ type = "inserter", area = area })) do i.destroy() end
    for _, c in pairs(s.find_entities_filtered({ name = "steel-chest", area = area })) do c.clear_items_inside() end
  end,
  [400] = function() local b = bay(); check("baseline", 1); probe_in(b).disconnect_from(red(chest1(b))) end,
  [490] = function() local b = bay(); check("after cut", 0); probe_in(b).connect_to(red(chest1(b)), false) end,
  [580] = function()
    check("after reconnect", 1)
    local b = bay()
    local ghost = b.stop.surface.create_entity({ name = "entity-ghost", inner_name = "smart-train-combinator",
      position = { b.bx + 8, b.y_stop - 3 }, force = "player" })
    local _, m2 = ghost.revive({ raise_revive = true })
    red(m2).connect_to(red(b.stop), false)
    storage.m2 = m2
  end,
  [670] = function() check("second main on the stop (conflict)", 0); storage.m2.destroy({ raise_destroy = true }) end,
  [760] = function() check("conflict gone", 1) end,
}
script.on_event(defines.events.on_tick, function(e) if steps[e.tick] then steps[e.tick]() end end)
