-- Builds the benchmark surface once: LOOPS one-way rail loops stacked vertically.
-- Each loop is a top trunk heading east and a bottom trunk heading west, joined
-- at both ends; between them, station bays branch off the top trunk and merge
-- into the bottom one. Every turn is a right turn, so trains with a single
-- locomotive work, and signals split the trunks at every switch.
--
-- One loop carries every module setup STC supports (see BAYS): single-resource
-- mains loading and unloading items or fluids with one or two wagons, a multi
-- module on a shared buffer and a multi module on typed probes. Cargo really
-- moves (inserters, pumps), so the buffers fill and drain.
--
-- Each loading bay starts with its own train parked at the stop, so no train
-- ever waits on a trunk: a train only leaves a bay once its next stop has room.
--
-- Rails are laid with LuaRailEnd.get_rail_extensions, the rail planner's own
-- geometry, so no rail position is hard-coded.

local LOOPS   = 6
local SURFACE = "bench"

local SP      = 22   -- tiles between two bays along the trunk
local L       = 44   -- length of a bay's straight section
local LOOP_DY = 110  -- vertical distance between two loops

local D  = defines.direction
local W  = defines.wire_connector_id
local RD = defines.rail_direction

-- Bays of one loop, in trunk order. `load` bays spawn a train; `heads = 2` puts
-- a second locomotive at the back. Multi bays only unload.
--   typed: { good, slots } - a typed probe per listed wagon slot.
local BAYS = {
  { role = "load",   kind = "item",  good = "iron-plate",   wagons = 1 },
  { role = "unload", kind = "item",  good = "iron-plate",   wagons = 1 },
  { role = "load",   kind = "item",  good = "copper-plate", wagons = 2, heads = 2 },
  { role = "multi",  kind = "item",  goods = { "iron-plate", "copper-plate", "coal" }, wagons = 2 },
  { role = "load",   kind = "fluid", good = "water",        wagons = 1 },
  { role = "unload", kind = "fluid", good = "water",        wagons = 1 },
  { role = "load",   kind = "item",  good = "coal",         wagons = 2 },
  { role = "typed",  kind = "item",  typed = { { good = "iron-plate", slots = { 1 } },
                                               { good = "copper-plate", slots = { 1, 2 } } }, wagons = 2 },
  { role = "load",   kind = "item",  good = "iron-plate",   wagons = 2 },
  { role = "unload", kind = "item",  good = "copper-plate", wagons = 2 },
  { role = "load",   kind = "fluid", good = "petroleum-gas", wagons = 2, heads = 2 },
  { role = "unload", kind = "fluid", good = "petroleum-gas", wagons = 2 },
  { role = "load",   kind = "item",  good = "iron-plate",   wagons = 1 },
  { role = "multi",  kind = "item",  goods = { "iron-plate", "copper-plate", "coal" }, wagons = 2 },
  { role = "load",   kind = "fluid", good = "water",        wagons = 1 },
  { role = "unload", kind = "fluid", good = "water",        wagons = 1 },
  { role = "load",   kind = "item",  good = "copper-plate", wagons = 2, heads = 2 },
  -- A custom category: two providers offer different goods under one name, a
  -- requester and a typed multi accept whatever arrives.
  { role = "load",   kind = "item",  good = "coal",         wagons = 2, category = "fuel" },
  { role = "load",   kind = "item",  good = "wood",         wagons = 2, category = "fuel" },
  { role = "unload", kind = "item",  category = "fuel",     wagons = 2 },
  { role = "typed",  kind = "item",  typed = { { good = "iron-plate", slots = { 1 } },
                                               { category = "fuel", slots = { 1, 2 } } }, wagons = 2 },
  -- One main drives two stops on one shared stock (`share` reuses the previous
  -- bay's main, and its chests join the previous bay's): it must spread its
  -- trains over both stops instead of calling the full count at each.
  { role = "load",   kind = "item",  good = "steel-plate",  wagons = 1, max_trains = 1 },
  { role = "load",   kind = "item",  good = "steel-plate",  wagons = 1, share = true },
  { role = "unload", kind = "item",  good = "steel-plate",  wagons = 1, max_trains = 1 },
  { role = "unload", kind = "item",  good = "steel-plate",  wagons = 1, share = true },
  -- One fluid at two temperatures: each pair must keep to its own stops (the
  -- temperature is in the station name), and a typed multi tells them apart.
  { role = "load",   kind = "fluid", good = "steam", temperature = 500, wagons = 1 },
  { role = "unload", kind = "fluid", good = "steam", temperature = 500, wagons = 1 },
  { role = "load",   kind = "fluid", good = "steam", temperature = 165, wagons = 1 },
  { role = "unload", kind = "fluid", good = "steam", temperature = 165, wagons = 1 },
  { role = "typed",  kind = "fluid", typed = { { good = "steam", temperature = 500, slots = { 1 } },
                                               { good = "steam", temperature = 165, slots = { 2 } } }, wagons = 2 },
}

-- Categories as a blueprint carries them (resolved by icon, created if absent).
local CATEGORIES = {
  fuel = { name = "Fuel", icon = { type = "virtual", name = "signal-F" }, kind = "item",
           members = { "coal", "wood" } },
}
local CATEGORY_TAG = { fuel = "[virtual-signal=stc2-category][virtual-signal=signal-F]" }

local function create(s, spec)
  spec.force = spec.force or "player"
  local e = s.create_entity(spec)
  if not e then error("stc-bench: cannot place " .. spec.name .. " at " .. serpent.line(spec.position)) end
  return e
end

local function wire(a, a_id, b, b_id)
  a.get_wire_connector(a_id, true).connect_to(b.get_wire_connector(b_id, true), false)
end

local function copper(a, b)
  local ca, cb = a.get_wire_connector(W.pole_copper, true), b.get_wire_connector(W.pole_copper, true)
  if not ca.is_connected_to(cb) then ca.connect_to(cb, false) end
end

-- STC entities go through a revived ghost so they receive their configuration
-- the way a blueprint delivers it (event.tags on script_raised_revive).
local function revive(s, name, position, tags, direction)
  local ghost = create(s, { name = "entity-ghost", inner_name = name, position = position,
                            direction = direction, tags = tags })
  local _, e = ghost.revive({ raise_revive = true })
  if not e then error("stc-bench: revive failed for " .. name) end
  return e
end

-- Station names exactly as STC builds them (build_station_name, wagon_run). A
-- category bay is named after its category, not its good.
local function good_tag(bay)
  if bay.category then return CATEGORY_TAG[bay.category] end
  return "[" .. bay.kind .. "=" .. bay.good .. "]"
    .. (bay.temperature and ("[virtual-signal=signal-thermometer-red]" .. bay.temperature) or "")
end
local function wagon_tag(kind) return (kind == "fluid") and "[item=fluid-wagon]" or "[item=cargo-wagon]" end
local function load_name(bay)
  return good_tag(bay) .. "[virtual-signal=stc2-load]" .. string.rep(wagon_tag(bay.kind), bay.wagons)
end
local function unload_name(bay)
  return good_tag(bay) .. string.rep(wagon_tag(bay.kind), bay.wagons) .. "[virtual-signal=stc2-unload]"
end

-- === Rails ==================================================================

local function end_at(rail, goal)
  for _, rd in pairs({ RD.front, RD.back }) do
    local e = rail.get_rail_end(rd)
    local l = e.location
    if l.direction == goal.direction and l.position.x == goal.position.x and l.position.y == goal.position.y then
      return e
    end
  end
  error("stc-bench: no rail end at " .. serpent.line(goal))
end

-- One rail piece from end `e`: turn 0 = straight, 1 = a 22.5 degree right turn.
local function extend(s, e, turn)
  local want = (e.location.direction + turn) % 16
  for _, x in pairs(e.get_rail_extensions("rail")) do
    if x.goal.direction == want and (turn ~= 0 or x.name == "straight-rail") then
      local r = s.create_entity({ name = x.name, position = x.position, direction = x.direction, force = "player" })
        or s.find_entity(x.name, x.position)
      if not r then error("stc-bench: cannot lay " .. x.name .. " at " .. serpent.line(x.position)) end
      return end_at(r, x.goal)
    end
  end
  error("stc-bench: no extension from " .. serpent.line(e.location))
end

local function straight(s, e, tiles)
  for _ = 1, tiles / 2 do e = extend(s, e, 0) end
  return e
end

local function turn_right(s, e)
  for _ = 1, 4 do e = extend(s, e, 1) end
  return e
end

-- A signal for the trains travelling through end `e`; false if the spot is taken
-- (next to a switch), so the caller can try one piece further.
local function try_signal(s, e, name)
  local l = e.out_signal_location
  local spec = { name = name or "rail-signal", position = l.position, direction = l.direction, force = "player" }
  if not s.can_place_entity(spec) then return false end
  return s.create_entity(spec) ~= nil
end

-- === Bays ===================================================================

-- Heading south on the bay at x = bx, the stop is on the west side; everything
-- else sits east of the track, one block of rows per wagon:
--   items:  +1.5 bulk inserter, +2.5 buffer chest, +3.5 fast inserter, +4.5 infinity chest
--   fluids: +2 pump, two storage tanks, +8.5 infinity pipe
-- Inserters and pumps face their pickup side: east loads the wagon, west
-- unloads it.
local function wagon_y(y_stop, k) return y_stop - 3 - 7 * k end

local function item_slot(s, bx, wy, loading, good)
  local chests = {}
  for i = 0, 5 do
    local y = wy - 2.5 + i
    local pick = loading and D.east or D.west
    create(s, { name = "bulk-inserter", position = { bx + 1.5, y }, direction = pick })
    chests[#chests + 1] = create(s, { name = "steel-chest", position = { bx + 2.5, y } })
    -- The outer side runs slower than the wagon side, so buffers rise and fall
    -- at a factory's pace instead of sitting full or empty.
    create(s, { name = "fast-inserter", position = { bx + 3.5, y }, direction = pick })
    local outer = create(s, { name = "infinity-chest", position = { bx + 4.5, y } })
    if loading then
      outer.set_infinity_container_filter(1, { name = good, count = 100, mode = "at-least" })
    else
      outer.remove_unfiltered_items = true
    end
  end
  for i = 2, #chests do wire(chests[i - 1], W.circuit_red, chests[i], W.circuit_red) end
  return chests[1]
end

local function fluid_slot(s, bx, wy, loading, good, temperature)
  local py = wy - 2.5
  create(s, { name = "pump", position = { bx + 2, py }, direction = loading and D.west or D.east })
  local t1 = create(s, { name = "storage-tank", position = { bx + 4.5, py + 1 }, direction = D.north })
  local t2 = create(s, { name = "storage-tank", position = { bx + 6.5, py + 4 }, direction = D.north })
  local ip = create(s, { name = "infinity-pipe", position = { bx + 8.5, py + 5 } })
  ip.set_infinity_pipe_filter(loading and { name = good, percentage = 1, mode = "at-least", temperature = temperature }
                                       or { name = good, percentage = 0, mode = "exactly" })
  wire(t1, W.circuit_red, t2, W.circuit_red)
  return t1
end

local function main_tags(bay, direction)
  return { stc2 = {
    kind = bay.kind, direction = direction, icon = bay.good, icon_quality = "normal",
    temperature = bay.temperature,
    wagon_type = (bay.kind == "fluid") and "fluid-wagon" or "cargo-wagon", wagon_quality = "normal",
    max_trains = bay.max_trains or 1, link_train_count = true, train_stop_name = true, name_wagon_count = true,
    link_priority = true, priority_level = "medium",
    cat_mode = bay.category ~= nil,
    category_def = bay.category and CATEGORIES[bay.category] or nil,
  } }
end

local function multi_tags(bay)
  local goods = {}
  for i, g in ipairs(bay.goods or {}) do goods[i] = { name = g, quality = "normal" } end
  return { stc2 = {
    kind = bay.kind, wagon_type = (bay.kind == "fluid") and "fluid-wagon" or "cargo-wagon",
    wagon_quality = "normal", goods = goods,
    link_priority = true, priority_level = "medium",
  } }
end

local function spawn_train(s, bx, y_stop, bay)
  local wagon = (bay.kind == "fluid") and "fluid-wagon" or "cargo-wagon"
  local front = create(s, { name = "locomotive", position = { bx, y_stop - 3 }, direction = D.south })
  for k = 1, bay.wagons do
    create(s, { name = wagon, position = { bx, wagon_y(y_stop, k) }, direction = D.south })
  end
  local locos = { front }
  if bay.heads == 2 then
    locos[2] = create(s, { name = "locomotive", position = { bx, wagon_y(y_stop, bay.wagons + 1) }, direction = D.north })
  end
  for _, loco in pairs(locos) do loco.get_fuel_inventory().insert({ name = "nuclear-fuel", count = 3 }) end
  local train = front.train
  if #train.carriages ~= bay.wagons + #locos then error("stc-bench: carriages did not couple") end
  train.schedule = { current = 1, records = {
    { station = load_name(bay),   wait_conditions = { { type = "full",  compare_type = "or" } } },
    { station = unload_name(bay), wait_conditions = { { type = "empty", compare_type = "or" } } },
  } }
  train.manual_mode = false
end

local function build_bay_equipment(s, bx, y_stop, bay, stop, prev)
  local loading = (bay.role == "load")
  local fluid = (bay.kind == "fluid")

  -- Power: a substation per wagon slot and one energy interface per bay.
  local previous
  for k = 1, bay.wagons do
    local sub = create(s, { name = "substation", position = { bx + (fluid and 10 or 7), wagon_y(y_stop, k) } })
    if previous then copper(previous, sub) end
    previous = sub
  end
  local eei = create(s, { name = "electric-energy-interface", position = { bx + 12, y_stop - 3 } })
  eei.electric_buffer_size = 1e12
  eei.power_production = 1e9

  local buffers = {}
  for k = 1, bay.wagons do
    local wy = wagon_y(y_stop, k)
    -- a typed bay's slot holds the good pinned on that slot's typed probe
    local good, temp = bay.good, bay.temperature
    for _, t in ipairs(bay.typed or {}) do
      for _, sk in ipairs(t.slots) do
        if sk == k and t.good then good, temp = t.good, t.temperature end
      end
    end
    buffers[k] = (fluid and good) and fluid_slot(s, bx, wy, loading, good, temp)
                 or item_slot(s, bx, wy, loading, bay.good)
  end

  if bay.share then
    wire(prev.main, W.circuit_red, stop, W.circuit_red)
    for k = 1, bay.wagons do wire(prev.buffers[k], W.circuit_red, buffers[k], W.circuit_red) end
    return prev.main, buffers
  end

  local main
  if bay.role == "multi" or bay.role == "typed" then
    main = revive(s, "stc-multi", { bx + 16, y_stop - 3 }, multi_tags(bay))
  else
    main = revive(s, "smart-train-combinator", { bx + 16, y_stop - 3 }, main_tags(bay, loading and "load" or "unload"))
  end
  wire(main, W.circuit_red, stop, W.circuit_red)

  local function probe(name, x, k, tags)
    local p = revive(s, name, { x, wagon_y(y_stop, k) }, tags, D.north)
    wire(main, W.circuit_red, p, W.combinator_output_red)
    wire(p, W.combinator_input_red, buffers[k], W.circuit_red)
  end
  if bay.role == "typed" then
    for i, t in ipairs(bay.typed) do
      for _, k in ipairs(t.slots) do
        local pin = t.category and { category_def = CATEGORIES[t.category], fluid = false }
                    or { name = t.good, quality = "normal", fluid = fluid, temperature = t.temperature }
        probe("stc-typed-probe", bx + 12.5 + i, k, { stc2_typed = pin })
      end
    end
  else
    for k = 1, bay.wagons do probe("stc2-buffer-probe", bx + 13.5, k) end
  end
  return main, buffers
end

-- The name a bay's stop starts with; STC renames it on its first refresh, and a
-- multi stop only carries a resource's name while it requests that resource.
local function initial_name(bay)
  if bay.role == "load" then return load_name(bay) end
  if bay.role == "unload" then return unload_name(bay) end
  return "stc-bench multi"
end

-- From the diverge point on the top trunk: a right turn down, the bay's straight
-- section with its stop, a right turn into the bottom trunk.
local function build_bay(s, e, bay, prev)
  e = turn_right(s, e)
  e = straight(s, e, 2)
  if not try_signal(s, e) then error("stc-bench: no room for a bay entry signal") end
  e = straight(s, e, L - 4)
  local bx, y_end = e.location.position.x, e.location.position.y
  if not try_signal(s, e) then error("stc-bench: no room for a bay exit signal") end
  e = straight(s, e, 2)
  turn_right(s, e)

  local y_stop = y_end - 3
  local stop = create(s, { name = "train-stop", position = { bx - 2, y_stop }, direction = D.south })
  stop.backer_name = initial_name(bay)
  local main, buffers = build_bay_equipment(s, bx, y_stop, bay, stop, prev)
  if bay.role == "load" then spawn_train(s, bx, y_stop, bay) end
  return { stop = stop, bx = bx, y_stop = y_stop, main = main, buffers = buffers }
end

local function build_loop(s, x0, top)
  local first = create(s, { name = "straight-rail", position = { x0 + 1, top }, direction = D.east })
  local e = end_at(first, { direction = D.east, position = { x = x0 + 2, y = top } })
  e = straight(s, e, 8)

  local diverges, merge_x = {}, {}
  for k = 1, #BAYS do
    if not try_signal(s, e) then error("stc-bench: no room for a trunk signal") end
    e = straight(s, e, 2)
    diverges[k] = e.make_copy()
    merge_x[e.location.position.x] = true
    e = straight(s, e, SP - 2)
  end
  e = straight(s, e, 8)

  -- East end: down to the bottom trunk.
  e = turn_right(s, e)
  e = straight(s, e, L)
  e = turn_right(s, e)

  local bays = {}
  for k, bay in ipairs(BAYS) do bays[k] = build_bay(s, diverges[k], bay, bays[k - 1]) end

  -- Bottom trunk, west to the loop's start column. Each bay merges at the x of
  -- its diverge point; the signal after the merge goes on the first free spot.
  local pending = false
  while e.location.position.x > x0 do
    if merge_x[e.location.position.x] then pending = true end
    if pending and try_signal(s, e) then pending = false end
    e = extend(s, e, 0)
  end

  -- West end: back up, closing onto the first rail.
  e = turn_right(s, e)
  e = straight(s, e, L)
  e = turn_right(s, e)
  local l = e.location
  if l.position.x ~= x0 or l.position.y ~= top or l.direction ~= D.east then
    error("stc-bench: loop did not close, ended at " .. serpent.line(l))
  end
  return bays
end

local function build()
  -- The loops span x from about -32 to `width`, y from 0 to `height`.
  local width = #BAYS * SP + 96
  local height = LOOPS * LOOP_DY
  local s = game.create_surface(SURFACE, { width = 2 * width + 128, height = 2 * height + 128 })
  s.generate_with_lab_tiles = true
  s.always_day = true
  for cx = -2, math.ceil(width / 32) do
    for cy = -2, math.ceil(height / 32) do s.request_to_generate_chunks({ cx * 32 + 16, cy * 32 + 16 }, 0) end
  end
  s.force_generate_chunk_requests()

  storage.bays = {}
  for i = 0, LOOPS - 1 do
    local bays = build_loop(s, 0, 1 + i * LOOP_DY)
    for k, b in ipairs(bays) do b.spec = BAYS[k]; b.loop = i + 1; storage.bays[#storage.bays + 1] = b end
  end
  -- Researched-level hand sizes: a wagon turns over in about half a minute, a
  -- buffer refills or drains a wagon's worth in a couple of minutes.
  game.forces.player.bulk_inserter_capacity_bonus = 10
  game.forces.player.inserter_stack_size_bonus = 2
  game.forces.player.chart(s, { { -64, -64 }, { width, height } })
end

local function send_to_bench(player)
  local s = game.surfaces[SURFACE]
  if s and player.surface ~= s then player.teleport({ -20, 1 }, s) end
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
  storage.arrivals = {}
  if #game.players == 0 then build_and_join() end
end)

commands.add_command("stc-bench", "Build the STC benchmark surface and go there", function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  storage.arrivals = storage.arrivals or {}
  if not build_and_join() and player then send_to_bench(player) end
end)

script.on_event(defines.events.on_player_created, function(event)
  send_to_bench(game.get_player(event.player_index))
end)

-- The cache test drives one known bay: the first single-resource item unload.
remote.add_interface("stc-bench", {
  -- Every bay: { stop, bx, y_stop, loop, spec }.
  bays = function() return storage.bays end,
  test_bay = function()
    for _, b in pairs(storage.bays or {}) do
      if b.spec.role == "unload" and b.spec.kind == "item" then
        return { stop = b.stop, bx = b.bx, y_stop = b.y_stop, wagons = b.spec.wagons }
      end
    end
  end,
})

-- A readable label per bay setup, e.g. "typed iron-plate+copper-plate x2".
local function bay_label(spec)
  local what = spec.good and (spec.good .. (spec.temperature and ("@" .. spec.temperature) or ""))
  if not what and spec.category then what = "category:" .. spec.category end
  if spec.goods then what = table.concat(spec.goods, "+") end
  if spec.typed then
    local t = {}
    for i, x in ipairs(spec.typed) do
      t[i] = x.good and (x.good .. (x.temperature and ("@" .. x.temperature) or "")) or ("category:" .. x.category)
    end
    what = table.concat(t, "+")
  end
  if spec.role == "load" and spec.category then what = what .. " for category:" .. spec.category end
  if spec.max_trains then what = what .. " shared A" elseif spec.share then what = what .. " shared B" end
  return spec.role .. " " .. what .. " x" .. spec.wagons
end

-- Every train arriving at a stop, by bay setup: proves every setup really cycles.
script.on_event(defines.events.on_train_changed_state, function(event)
  local t = event.train
  if t.state ~= defines.train_state.wait_station or not (t.station and t.station.valid) then return end
  if not storage.stop_label then
    storage.stop_label = {}
    for _, b in pairs(storage.bays or {}) do storage.stop_label[b.stop.unit_number] = bay_label(b.spec) end
  end
  local n = storage.stop_label[t.station.unit_number] or t.station.backer_name
  -- A multi stop still carries the requested good's name when the train lands.
  if n:sub(1, 5) == "multi" or n:sub(1, 5) == "typed" then
    local name = t.station.backer_name
    local fl, temp = name:match("%[fluid=([^%]]+)%]%[virtual%-signal=signal%-thermometer%-red%](%-?%d+)")
    n = n .. " <- " .. (name:find("stc2-category", 1, true) and "category"
                        or (fl and (fl .. "@" .. temp))
                        or name:match("%[item=([^%]]+)%]") or name:match("%[fluid=([^%]]+)%]") or "?")
  end
  storage.arrivals[n] = (storage.arrivals[n] or 0) + 1
end)

-- Health report in the log, so a headless run proves the map actually works.
script.on_nth_tick(1800, function()
  local s = game.surfaces[SURFACE]
  if not s then return end
  local states = {}
  for _, t in pairs(game.train_manager.get_trains({ surface = s })) do
    local k = tostring(t.state)
    for n, v in pairs(defines.train_state) do if v == t.state then k = n end end
    states[k] = (states[k] or 0) + 1
  end
  local total = 0
  for _, n in pairs(storage.arrivals or {}) do total = total + n end
  -- Shared stops of the first loop: their limits must add up to what the main calls.
  local shared = {}
  for _, b in pairs(storage.bays or {}) do
    if b.loop == 1 and (b.spec.max_trains or b.spec.share) and b.stop.valid then
      shared[#shared + 1] = b.spec.role .. (b.spec.share and "B" or "A") .. " limit " .. b.stop.trains_limit
        .. " count " .. b.stop.trains_count
    end
  end
  -- Fluid temperature bays of the first loop: the name STC gives each stop.
  local temps = {}
  for _, b in pairs(storage.bays or {}) do
    local tb = b.spec.temperature or (b.spec.typed and b.spec.kind == "fluid")
    if b.loop == 1 and tb and b.stop.valid then
      temps[#temps + 1] = bay_label(b.spec) .. " = " .. b.stop.backer_name
    end
  end
  log("stc-bench tick " .. game.tick .. " trains " .. serpent.line(states) .. " arrivals " .. total
    .. " by stop " .. serpent.line(storage.arrivals)
    .. " shared " .. serpent.line(shared)
    .. " temps " .. serpent.line(temps))
end)
