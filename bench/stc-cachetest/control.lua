-- Unloading stop of line 0: L = 1 only while the cached buffer list holds
-- room for a wagon, so every step below depends on the wire cache.
local W = defines.wire_connector_id
local function s() return game.surfaces.bench end
local function one(name, pos) return s().find_entities_filtered({ name = name, position = pos, radius = 0.6 })[1] end
local STOP = { 55, -497 }
local function limit() return one("train-stop", STOP).trains_limit end
local function red(e) return e.get_wire_connector(W.circuit_red, true) end
local function probe_in() return one("stc2-buffer-probe", { 52.5, -494 }).get_wire_connector(W.combinator_input_red, true) end
local function chest1() return one("steel-chest", { 47.5, -496.5 }) end
local function check(tag, want)
  local got = limit()
  log("CACHETEST " .. tag .. " limit=" .. got .. " want=" .. want .. ((got == want) and " OK" or " FAIL"))
end
local steps = {
  [300] = function()
    for _, i in pairs(s().find_entities_filtered({ type = "inserter", area = { { 41, -499.5 }, { 49, -492 } } })) do i.destroy() end
    for _, c in pairs(s().find_entities_filtered({ name = "steel-chest", area = { { 41, -498 }, { 49, -495 } } })) do c.clear_items_inside() end
  end,
  [400] = function() check("baseline", 1); probe_in().disconnect_from(red(chest1())) end,
  [490] = function() check("after cut", 0); probe_in().connect_to(red(chest1()), false) end,
  [580] = function()
    check("after reconnect", 1)
    local ghost = s().create_entity({ name = "entity-ghost", inner_name = "smart-train-combinator", position = { 59, -497 }, force = "player" })
    local _, m2 = ghost.revive({ raise_revive = true })
    red(m2).connect_to(red(one("train-stop", STOP)), false)
    STC_M2 = m2
  end,
  [670] = function() check("second main on the stop (conflict)", 0); STC_M2.destroy({ raise_destroy = true }) end,
  [760] = function() check("conflict gone", 1) end,
}
script.on_event(defines.events.on_tick, function(e) if steps[e.tick] then steps[e.tick]() end end)
