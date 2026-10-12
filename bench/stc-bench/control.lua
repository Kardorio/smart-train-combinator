-- Builds the benchmark surface once, in on_init: LINES straight double-tracked
-- lines, each with a loading stop at its west end, an unloading stop at its east
-- end and one double-headed train shuttling between them. Every stop is driven
-- by its own STC main, so the map holds 2 * LINES mains and LINES trains.
--
-- Straight lines only: double-headed trains need no loop, and placing curved
-- rails from a script is fragile. Cargo really moves (inserters, buffer chests),
-- so the buffers fill and drain and the mains see changing contents.

local LINES   = 100
local SPACING = 10      -- tiles between two lines (room for the station clusters)
local RAIL_X  = 61      -- rails span -RAIL_X .. RAIL_X
local STOP_X  = 55      -- west stop at -STOP_X, east stop at +STOP_X
local SURFACE = "bench"
local GOOD    = "iron-plate"

local D = defines.direction
local W = defines.wire_connector_id

local NAME_LOAD   = "[item=" .. GOOD .. "][virtual-signal=stc2-load][item=cargo-wagon]"
local NAME_UNLOAD = "[item=" .. GOOD .. "][item=cargo-wagon][virtual-signal=stc2-unload]"

local function create(s, spec)
  spec.force = spec.force or "player"
  local e = s.create_entity(spec)
  if not e then error("stc-bench: cannot place " .. spec.name .. " at " .. serpent.line(spec.position)) end
  return e
end

-- Through a revived ghost so the main receives its configuration the way a
-- blueprint delivers it (event.tags.stc2 on script_raised_revive).
local function create_main(s, position, direction)
  local ghost = create(s, {
    name = "entity-ghost", inner_name = "smart-train-combinator", position = position,
    tags = { stc2 = {
      kind = "item", direction = direction, icon = GOOD, icon_quality = "normal",
      wagon_type = "cargo-wagon", wagon_quality = "normal", max_trains = 1,
      link_train_count = true, train_stop_name = true, name_wagon_count = true,
      link_priority = true, priority_level = "medium",
    } },
  })
  local _, main = ghost.revive({ raise_revive = true })
  if not main then error("stc-bench: main revive failed") end
  return main
end

local function wire(a, a_id, b, b_id)
  a.get_wire_connector(a_id, true).connect_to(b.get_wire_connector(b_id, true), false)
end

local function pole(s, position, link_to)
  local p = create(s, { name = "medium-electric-pole", position = position })
  if not link_to then return p end
  -- A pole created by script may already have auto-connected, so connect_to
  -- returning false is not a failure: check the link itself.
  local a, b = p.get_wire_connector(W.pole_copper, true), link_to.get_wire_connector(W.pole_copper, true)
  if not a.is_connected_to(b) and not a.connect_to(b, false) then
    error("stc-bench: poles too far apart at " .. serpent.line(position))
  end
  return p
end

-- One station. `side` is -1 above the rail (west, loading) or +1 below it (east,
-- unloading). The STC cluster sits next to the stop; the cargo handling runs
-- along the stopped wagon, WAGON_DX tiles from the stop towards the line centre.
--   load:   infinity chest -> inserter -> buffer chest -> inserter -> wagon
--   unload: wagon -> inserter -> buffer chest -> inserter -> voiding infinity chest
-- Every inserter faces north: an inserter's direction is its pickup side.
local WAGON_DX = 10
local function build_station(s, x, rail_y, side, direction)
  local stop = create(s, {
    name = "train-stop", position = { x, rail_y + 2 * side },
    direction = (side < 0) and D.west or D.east,
  })
  stop.backer_name = (direction == "load") and NAME_LOAD or NAME_UNLOAD

  -- m mirrors the cluster so it always extends towards the wagon.
  local m = (side < 0) and 1 or -1
  local y = rail_y + 5 * side
  local main  = create_main(s, { x, y }, direction)
  local probe = create(s, { name = "stc2-buffer-probe", position = { x + 2.5 * m, y }, direction = D.north })
  local hub = pole(s, { x + 1.5 * m, y + 2.5 * side })
  local eei = create(s, { name = "electric-energy-interface", position = { x - 2 * m, y + 2 * side } })
  eei.electric_buffer_size = 1e12
  eei.power_production = 1e9

  wire(main, W.circuit_red, stop, W.circuit_red)
  wire(main, W.circuit_red, probe, W.combinator_output_red)

  local wx = x + WAGON_DX * m
  local near = pole(s, { wx - 3.5 * m, rail_y + 3.5 * side }, hub)
  pole(s, { wx + 3.5 * m, rail_y + 3.5 * side }, near)
  local previous = probe
  local previous_id = W.combinator_input_red
  for k = 0, 5 do
    local cx = wx - 2.5 * m + k * m
    local buffer = create(s, { name = "steel-chest", position = { cx, rail_y + 2.5 * side } })
    local outer  = create(s, { name = "infinity-chest", position = { cx, rail_y + 4.5 * side } })
    create(s, { name = "bulk-inserter", position = { cx, rail_y + 1.5 * side }, direction = D.north })
    create(s, { name = "bulk-inserter", position = { cx, rail_y + 3.5 * side }, direction = D.north })
    if direction == "load" then
      outer.set_infinity_container_filter(1, { name = GOOD, count = 100, mode = "at-least" })
    else
      outer.remove_unfiltered_items = true
    end
    wire(previous, previous_id, buffer, W.circuit_red)
    previous, previous_id = buffer, W.circuit_red
  end
end

local function build_train(s, rail_y)
  local front = create(s, { name = "locomotive", position = { 7, rail_y }, direction = D.east })
  create(s, { name = "cargo-wagon", position = { 0, rail_y }, direction = D.east })
  local rear  = create(s, { name = "locomotive", position = { -7, rail_y }, direction = D.west })
  for _, loco in pairs({ front, rear }) do
    loco.get_fuel_inventory().insert({ name = "nuclear-fuel", count = 3 })
  end
  local train = front.train
  if #train.carriages ~= 3 then error("stc-bench: carriages did not couple") end
  train.schedule = { current = 1, records = {
    { station = NAME_LOAD,   wait_conditions = { { type = "full",  compare_type = "or" } } },
    { station = NAME_UNLOAD, wait_conditions = { { type = "empty", compare_type = "or" } } },
  } }
  train.manual_mode = false
end

local function build()
  local half = LINES * SPACING / 2 + 32
  local s = game.create_surface(SURFACE, { width = 2 * RAIL_X + 64, height = 2 * half })
  s.generate_with_lab_tiles = true
  s.always_day = true
  s.request_to_generate_chunks({ 0, 0 }, math.ceil(half / 32) + 1)
  s.force_generate_chunk_requests()

  for i = 0, LINES - 1 do
    local rail_y = 1 + (i - LINES / 2) * SPACING
    for x = -RAIL_X, RAIL_X, 2 do
      create(s, { name = "straight-rail", position = { x, rail_y }, direction = D.east })
    end
    build_station(s, -STOP_X, rail_y, -1, "load")
    build_station(s,  STOP_X, rail_y,  1, "unload")
    build_train(s, rail_y)
  end
  -- Researched-level hand size, so a wagon turns over in seconds, not minutes.
  game.forces.player.bulk_inserter_capacity_bonus = 10
  game.forces.player.chart(s, { { -RAIL_X - 32, -half }, { RAIL_X + 32, half } })
end

local function send_to_bench(player)
  local s = game.surfaces[SURFACE]
  if s and player.surface ~= s then player.teleport({ 0, 0 }, s) end
end

local function build_and_join()
  if game.surfaces[SURFACE] then return false end
  build()
  for _, player in pairs(game.players) do send_to_bench(player) end
  return true
end

-- on_init also fires when the mod is added to an existing save: build on its own
-- only in a brand-new game (no player yet), never inside a real factory.
script.on_init(function()
  if #game.players == 0 then build_and_join() end
end)

commands.add_command("stc-bench", "Build the STC benchmark surface and go there", function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  if not build_and_join() and player then send_to_bench(player) end
end)

script.on_event(defines.events.on_player_created, function(event)
  send_to_bench(game.get_player(event.player_index))
end)

-- Health report in the log, so a headless run proves the map actually works.
script.on_nth_tick(1800, function()
  local s = game.surfaces[SURFACE]
  if not s then return end
  local states, names, limits = {}, {}, {}
  for _, t in pairs(game.train_manager.get_trains({ surface = s })) do
    local k = tostring(t.state)
    for n, v in pairs(defines.train_state) do if v == t.state then k = n end end
    if t.speed ~= 0 then k = k .. "/moving" end
    states[k] = (states[k] or 0) + 1
  end
  for _, stop in pairs(s.find_entities_filtered({ name = "train-stop" })) do
    names[stop.backer_name] = (names[stop.backer_name] or 0) + 1
    local l = stop.backer_name:sub(-12) .. "=" .. tostring(stop.trains_limit)
    limits[l] = (limits[l] or 0) + 1
  end
  log("stc-bench tick " .. game.tick .. " train states " .. serpent.line(states)
    .. " stop names " .. serpent.line(names) .. " limits " .. serpent.line(limits))
end)

