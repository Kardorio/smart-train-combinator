-- Smart Train Combinator - state, wiring discovery, buffer evaluation, dispatch
-- and train-stop driving. No GUI and no event registration here.

local C = require("scripts.constants")
local DIRECTION = C.DIRECTION
local INPUT_CONNECTORS = C.INPUT_CONNECTORS
local ITEM_STORAGE_TYPES = C.ITEM_STORAGE_TYPES
local KIND = C.KIND
local LEASH_CONNECTORS = C.LEASH_CONNECTORS
local MAIN = C.MAIN
local MULTI = C.MULTI
local POWER = C.POWER
local PROBE = C.PROBE
local TEMP = C.TEMP
local TYPED = C.TYPED
local W = C.W
local is_multi = C.is_multi

local CAT = require("scripts.categories")

local function ensure_storage()
  CAT.ensure()
  storage.mains = storage.mains or {}
  storage.guis  = storage.guis  or {}  -- player_index -> main unit_number (base window open)
  storage.monitor_pref = storage.monitor_pref or {}  -- player_index -> bool: show monitor window
  storage.mon_unit = storage.mon_unit or {}  -- player_index -> "stacks"|"units": monitor amount unit (items only)
  storage.mon_fold = storage.mon_fold or {}  -- player_index -> { [resource index] = true }: expanded probe rows
  storage.hist_fold = storage.hist_fold or {}  -- player_index -> bool: arrival history expanded
  storage.stopcfg_pref = storage.stopcfg_pref or {}  -- player_index -> bool: show stop-config window
  storage.netcfg_pref  = storage.netcfg_pref  or {}  -- player_index -> bool: show circuit-condition window
  storage.typed      = storage.typed      or {}  -- typed-probe unit_number -> { name, quality } (pinned resource)
  storage.typed_guis = storage.typed_guis or {}  -- player_index -> typed-probe unit_number (its window open)
  storage.ghost_mains = storage.ghost_mains or {}  -- ghost unit_number -> detached state edited by an open window
  storage.ghost_typed = storage.ghost_typed or {}  -- ghost unit_number -> typed-probe ghost whose window is open
  storage.overview_guis    = storage.overview_guis    or {}  -- player_index -> true when the overview screen is open
  storage.overview_filters = storage.overview_filters or {}  -- player_index -> { type, resource, direction, storage }
  storage.overview_sig     = storage.overview_sig     or {}  -- player_index -> signature of the rows last built (rebuild vs update)
  storage.next_slot        = storage.next_slot        or 0   -- tick slot handed to the next main without one
  storage.deep_phase       = storage.deep_phase       or 0   -- deep-pass phase (0..9) handed with the next slot
  storage.unslotted        = storage.unslotted        or {}  -- main unit_number -> true until the tick loop gives it a slot
  if not storage.slots then                                 -- tick slot -> { [main unit_number] = true }
    storage.slots = {}
    for un in pairs(storage.mains) do storage.unslotted[un] = true end
  end
  CAT.migrate()
end

local function default_state(entity)
  return {
    entity         = entity,
    kind           = KIND.ITEM,
    direction      = DIRECTION.LOAD,
    storage        = false,      -- single module + loading: add the storage icon to the auto-name (no mechanical change)
    icon           = nil,        -- tracked item/fluid name
    icon_quality   = "normal",   -- quality of the tracked item (items only)
    temperature    = nil,        -- fluid temperature in the station name (single module); nil = none
    -- Single module: tracks either `icon` or a custom category, never both.
    -- cat_mode stays on while no category is picked yet.
    cat_mode       = false,
    category       = nil,
    wagon_type     = nil,        -- chosen rolling-stock prototype name (modded/nullius wagons included)
    wagon_quality  = "normal",
    max_trains     = 1,
    output_signal  = { type = "virtual", name = "signal-L", quality = "normal" },
    link_train_count = true,
    train_stop_name  = true,   -- auto-rename the station by default (with the wagon count)
    name_wagon_count = true,    -- include the wagon (probe) count in the auto-name
    priority_level   = "medium",   -- high / important / medium / low
    link_priority    = true,   -- drive the stop priority by default (at the medium band)
    priority_output_signal = { type = "virtual", name = "signal-P", quality = "normal" },
    -- Multi-resource module (MULTI): a list of tracked goods + the FIFO dispatch
    -- state. Empty / unused on the classic single-good main.
    goods          = {},        -- { { name, quality }, ... } up to MAX_GOODS (items); 1 entry for fluids
    request_queue  = {},        -- FIFO of good indices waiting for a train
    active_request = nil,       -- good index currently committed (station named for it, L=1)
    released_train_id = nil,    -- id of the train we already released the active request on
    -- Arrival history, newest first: { { tick, icon, quality, fluid }, ... }
    history        = {},
    seen_train_id  = nil,       -- train currently at the quay, already recorded
    -- Enable gate ("active si condition") - applies to BOTH modules. While the
    -- condition is false, the module requests 0 trains (the stop stays active).
    gate_enabled   = false,
    gate_signal    = nil,                 -- left operand (signal)
    gate_op        = "<",                 -- one of < > = >= <= !=
    gate_use_const = true,                -- right operand is a constant (else gate_signal2)
    gate_constant  = 0,
    gate_signal2   = nil,                 -- right operand when gate_use_const is false
    -- caches
    probes      = {},
    stops       = {},
    trains_call = nil,
    current_priority = nil,
    eval        = nil,
  }
end

-- Priority band base per level (each band is 50 wide; higher = preferred by trains).
local PRIORITY_BANDS  = { low = 50, medium = 100, important = 150, high = 200 }
local PRIORITY_LEVELS = { "high", "important", "medium", "low" }  -- drop-down order
local function level_index(level)
  for i, l in ipairs(PRIORITY_LEVELS) do if l == level then return i end end
  return 3 -- medium
end

-- Fill in fields added in later versions on states saved by earlier ones, so a
-- main placed before a field existed doesn't carry a nil where code expects a value.
local function migrate_state(state)
  if state.kind == nil             then state.kind = KIND.ITEM end
  if state.direction == nil        then state.direction = DIRECTION.LOAD end
  if state.storage == nil          then state.storage = false end
  if state.cat_mode == nil         then state.cat_mode = state.category ~= nil end
  if state.icon_quality == nil     then state.icon_quality = "normal" end
  if state.wagon_quality == nil    then state.wagon_quality = "normal" end
  if state.max_trains == nil       then state.max_trains = 1 end
  if state.link_train_count == nil then state.link_train_count = true end
  if state.train_stop_name == nil  then state.train_stop_name = false end
  if state.name_wagon_count == nil then state.name_wagon_count = true end
  state.auto_enable = nil  -- removed feature: clear any leftover from older states
  if state.output_signal == nil    then state.output_signal = { type = "virtual", name = "signal-L", quality = "normal" } end
  if state.output_signal and state.output_signal.quality == nil then state.output_signal.quality = "normal" end
  if state.priority_level == nil   then state.priority_level = "medium" end
  if state.link_priority == nil    then state.link_priority = false end
  if state.priority_output_signal == nil then state.priority_output_signal = { type = "virtual", name = "signal-P", quality = "normal" } end
  if state.priority_output_signal and state.priority_output_signal.quality == nil then state.priority_output_signal.quality = "normal" end
  -- Multi-resource + FIFO fields
  state.goods         = state.goods or {}
  state.request_queue = state.request_queue or {}
  -- Arrival history (newest first, capped at HISTORY_MAX)
  state.history = state.history or {}
  -- Enable gate fields
  if state.gate_enabled == nil   then state.gate_enabled = false end
  if state.gate_op == nil        then state.gate_op = "<" end
  if state.gate_use_const == nil then state.gate_use_const = true end
  if state.gate_constant == nil  then state.gate_constant = 0 end
  state.stop   = nil  -- replaced by stops list
  state.stops  = state.stops or {}
  state.probes = state.probes or {}
end

local function migrate_all()
  ensure_storage()
  for _, state in pairs(storage.mains) do migrate_state(state) end
  -- Dropped features: the side panels are glued to the base window, so remembered
  -- positions became dead weight. Overview filters are no longer persisted.
  storage.win_loc = nil
  storage.overview_filters = {}
end

-- Config fields persisted through blueprints / copy-paste (everything the player
-- sets; never the transient caches like probes/stop/eval).
local CONFIG_FIELDS = {
  "kind", "direction", "storage", "icon", "icon_quality", "temperature", "cat_mode", "wagon_type", "wagon_quality",
  "max_trains", "output_signal", "link_train_count", "train_stop_name", "name_wagon_count",
  "priority_level", "link_priority", "priority_output_signal",
  "goods",
  "gate_enabled", "gate_signal", "gate_op", "gate_use_const", "gate_constant", "gate_signal2",
}

local function copy_goods(goods)
  local out = {}
  for i, g in ipairs(goods or {}) do out[i] = { name = g.name, quality = g.quality, temperature = g.temperature } end
  return out
end

local function config_of(state)
  local c = {}
  for _, k in pairs(CONFIG_FIELDS) do c[k] = state[k] end
  c.goods = copy_goods(state.goods)  -- detach so copy-paste/blueprint don't alias the live list
  c.category_def = CAT.snapshot(state.category)
  return c
end

local function apply_config(state, cfg)
  if type(cfg) ~= "table" then return end
  for _, k in pairs(CONFIG_FIELDS) do
    if cfg[k] ~= nil then state[k] = cfg[k] end
  end
  state.temperature = TEMP.parse(cfg.temperature)  -- none in the source clears it
  state.goods = copy_goods(cfg.goods)  -- detach from the source state's live list
  state.category = CAT.resolve(state.entity.force.index, cfg.category_def)
  migrate_state(state)
  if state.cat_mode then state.icon, state.storage = nil, false end
end

-- Buffer and wire-topology helpers, grouped in one table: the main chunk is close
-- to Lua's 200-local limit, so related functions share a single local instead of
-- taking one each.
local BUF = {}

-- ===========================================================================
-- Circuit traversal
-- ===========================================================================
-- Record the circuit network behind one connector into `nets`, once per network.
-- With `keep_empty`, a connector with no network is recorded too, so that a wire
-- later attached to it is noticed.
function BUF.note_net(nets, entity, cid, keep_empty)
  local net = entity.get_circuit_network(cid)
  if net then
    if nets.ids[net.network_id] then return end
    nets.ids[net.network_id] = true
    nets.list[#nets.list + 1] = { e = entity, cid = cid, id = net.network_id, count = net.connected_circuit_count }
  elseif keep_empty then
    nets.list[#nets.list + 1] = { e = entity, cid = cid }
  end
end

-- `nets` (optional) collects every network the walk crosses, for BUF.topology_fresh.
local function walk_network(entity, connector_groups, nets)
  local found, found_set = {}, {}
  for _, connector_ids in pairs(connector_groups) do
    -- `seen` is per colour: an entity already found via red must still relay
    -- the green pass (and vice versa), only `found` is deduplicated.
    local seen = { [entity.unit_number] = true }
    local queue = { entity }
    while #queue > 0 do
      local node = table.remove(queue)
      for _, cid in pairs(connector_ids) do
        local connector = node.get_wire_connector(cid, false)
        if connector then
          if nets then BUF.note_net(nets, node, cid, node == entity) end
          for _, conn in pairs(connector.connections) do
            local target = conn.target and conn.target.owner
            if target and target.valid and not seen[target.unit_number] then
              seen[target.unit_number] = true
              if not found_set[target.unit_number] then
                found_set[target.unit_number] = true
                table.insert(found, target)
              end
              table.insert(queue, target)
            end
          end
        end
      end
    end
  end
  return found
end

-- There is no wire event: a wire added or removed shows only as a change in the
-- networks it touches. An existing network keeps its network_id through such
-- changes but its connected_circuit_count moves, so the cached topology is valid
-- while every network recorded by the last walk still has the same id and count.
-- That misses a wire removed and another added between two checks (same count),
-- hence the full walk the tick loop still forces every ten passes.
function BUF.topology_fresh(state)
  local nets = state.topo_nets
  if not nets then return false end
  for _, r in pairs(nets.list) do
    if not r.e.valid then return false end
    local net = r.e.get_circuit_network(r.cid)
    if net then
      if net.network_id ~= r.id or net.connected_circuit_count ~= r.count then return false end
    elseif r.id then
      return false
    end
  end
  return true
end

-- A train stop must be driven by exactly ONE main. Walked from the stop's side
-- (both colours), so every main wired to a contested stop sees the conflict —
-- including when the two mains reach it through different wire colours.
local function stops_conflict(state, nets)
  for _, stop in pairs(state.stops or {}) do
    if stop.valid then
      local mains = 0
      for _, e in pairs(walk_network(stop, LEASH_CONNECTORS, nets)) do
        if e.name == MAIN or e.name == MULTI then mains = mains + 1 end
      end
      if mains >= 2 then return true end
    end
  end
  return false
end

-- Only chests and tanks are worth keeping from a probe's input network: the rest
-- of a wide network would just bloat the save.
function BUF.storages(entities)
  local out = {}
  for _, e in pairs(entities) do
    if ITEM_STORAGE_TYPES[e.type] or e.type == "storage-tank" then out[#out + 1] = e end
  end
  return out
end

-- Walk the wires once and cache everything the refresh needs from them: probes,
-- stops, the stop-conflict flag and the chests and tanks on each probe's input. Skipped while
-- the recorded networks are unchanged (BUF.topology_fresh).
local function discover(state)
  if BUF.topology_fresh(state) then return end
  local nets = { ids = {}, list = {} }
  local probes, typed, stops = {}, {}, {}
  for _, e in pairs(walk_network(state.entity, LEASH_CONNECTORS, nets)) do
    if e.name == PROBE then
      table.insert(probes, e)
    elseif e.name == TYPED then
      table.insert(typed, e)
    elseif e.type == "train-stop" then
      table.insert(stops, e)  -- support several stops wired to one main
    end
  end
  state.probes       = probes
  state.typed_probes = typed
  state.stops        = stops
  state.conflict     = stops_conflict(state, nets)
  state.probe_walk   = {}
  for _, list in pairs({ probes, typed }) do
    for _, probe in pairs(list) do
      state.probe_walk[probe.unit_number] = BUF.storages(walk_network(probe, INPUT_CONNECTORS, nets))
    end
  end
  state.topo_nets = nets
end

-- The main's power tap: a hidden always-on consumer glued onto the main (a
-- constant combinator can't draw power by itself). Created on build, and
-- recreated on demand here so mains from saves made before this feature pick
-- one up on their next refresh.
local function ensure_power(state)
  local p = state.power
  if p and p.valid then return p end
  local e = state.entity
  p = e.surface.find_entities_filtered({ name = POWER, position = e.position, radius = 0.5 })[1]
      or e.surface.create_entity({ name = POWER, position = e.position, force = e.force })
  if p then p.destructible = false end
  state.power = p
  return p
end

-- True if any wired probe (generic or typed) has an empty energy buffer.
local function probes_unpowered(state)
  for _, list in pairs({ state.probes, state.typed_probes }) do
    for _, p in pairs(list or {}) do
      if p.valid and p.energy == 0 then return true end
    end
  end
  return false
end

-- ===========================================================================
-- Capacity + per-probe read
-- ===========================================================================
-- Capacity of one wagon for the tracked good, read from the chosen rolling-stock
-- prototype (so modded/nullius wagons and quality are accounted for). nil until
-- a wagon (and, for items, a tracked item) is configured.
-- Per-wagon capacity for a given good, optionally split across `m` goods.
--   * single-good main: m = 1  -> a full wagon for the tracked good.
--   * multi module (shared buffer): m = #goods -> the wagon's SLOTS are divided
--     evenly so each good gets floor(slots / m) stacks ("autant de fer que de
--     charbon", égalité en stacks). Fluids are never split (a fluid wagon holds
--     a single fluid), so m is ignored for fluid-wagons.
-- nil until a wagon (and, for items, the good) is configured.
local function per_wagon_capacity_for(state, icon, m)
  if not state.wagon_type then return nil end
  local wagon = prototypes.entity[state.wagon_type]
  if not wagon then return nil end
  local q = prototypes.quality[state.wagon_quality or "normal"]
  if wagon.type == "fluid-wagon" then
    return wagon.get_fluid_capacity(q)
  elseif wagon.type == "cargo-wagon" then
    if not icon then return nil end
    local item = prototypes.item[icon]
    if item then
      local slots = wagon.get_inventory_size(defines.inventory.cargo_wagon, q)
      if m and m > 1 then slots = math.floor(slots / m) end
      if slots < 1 then slots = 1 end
      return slots * item.stack_size
    end
  end
end

-- Classic single-good per-wagon capacity (no split).
local function per_wagon_capacity(state)
  return per_wagon_capacity_for(state, state.icon, 1)
end

local function wagon_filter(kind)
  return { { filter = "type", type = (kind == KIND.FLUID) and "fluid-wagon" or "cargo-wagon" } }
end


-- The buffer entities (chests / tanks) wired to a probe's input, as a list.
function BUF.of_probe(state, probe)
  local out = {}
  local walked = state.probe_walk and state.probe_walk[probe.unit_number]
    or walk_network(probe, INPUT_CONNECTORS)
  for _, e in pairs(walked) do
    if e.valid and ((state.kind == KIND.ITEM and ITEM_STORAGE_TYPES[e.type])
                    or (state.kind == KIND.FLUID and e.type == "storage-tank")) then
      out[#out + 1] = e
    end
  end
  return out
end

-- Walk every probe's input network ONCE and keep both things the evaluators need:
-- the buffer list per probe, and how many probes each buffer is wired to. Walking
-- the network is the expensive part (a BFS per probe, on every pass), so it must
-- not be repeated to answer the second question.
--
-- The share matters because a chest wired to two probes is one physical chest
-- serving two wagons: each may only count its fraction, or the same slots are
-- promised twice and the module calls trains for room that does not exist.
function BUF.scan(state, list)
  local scan = { buffers = {}, share = {} }
  for _, probe in pairs(list or {}) do
    if probe.valid then
      local bufs = BUF.of_probe(state, probe)
      scan.buffers[probe.unit_number] = bufs
      for _, e in pairs(bufs) do
        scan.share[e.unit_number] = (scan.share[e.unit_number] or 0) + 1
      end
    end
  end
  return scan
end

-- Honour the RED BAR: slots locked behind it cannot be filled by inserters,
-- so counting them would promise room that no train can ever use. get_bar()
-- is the 1-based index where the red area starts, hence bar-1 usable slots.
function BUF.usable_slots(inv)
  local u = #inv
  if inv.supports_bar() then
    local bar = inv.get_bar()
    if bar and bar >= 1 and bar - 1 < u then u = bar - 1 end
  end
  return u
end

-- Total buffer SLOTS wired to a probe's input (items), or total tank fluid
-- capacity (fluids). Computed once per probe; per-good capacity is then
-- slots * stack_size(good) for items, or this value directly for fluids.
-- `scan` (optional) supplies the pre-walked buffer list and divides each buffer by
-- the number of probes sharing it.
function BUF.units(state, probe, scan)
  local units = 0
  local bufs = scan and scan.buffers[probe.unit_number] or BUF.of_probe(state, probe)
  for _, e in pairs(bufs) do
    local u
    if state.kind == KIND.FLUID then
      u = e.prototype.get_fluid_capacity(e.quality)
    else
      local inv = e.get_inventory(defines.inventory.chest)
      if inv then
        u = BUF.usable_slots(inv)
      else
        u = e.prototype.get_inventory_size(defines.inventory.chest, e.quality)
      end
    end
    local k = scan and scan.share[e.unit_number] or 1
    if k and k > 1 then u = u / k end
    units = units + u
  end
  return units
end

-- The category a module currently works for, if it still exists and matches the
-- module's Type. A multi module works for the category of its active request.
function BUF.category(state)
  local id = state.cat_mode and state.category or nil
  if is_multi(state) then id = state.active_category end
  local c = CAT.get(id)
  return (c and c.kind == state.kind) and id or nil
end

-- Fluid temperature of the resource being named: the single module's own
-- setting, or the multi module's active request. nil for items and categories.
function BUF.temperature(state)
  if state.kind ~= KIND.FLUID or BUF.category(state) then return nil end
  if is_multi(state) then return state.active_temperature end
  return (not state.cat_mode) and state.temperature or nil
end

-- One wagon's worth for a category, which has no stack size to scale by: the
-- cargo wagon's slots, or the fluid wagon's capacity.
function BUF.cat_wagon(state)
  if not state.wagon_type then return nil end
  local wagon = prototypes.entity[state.wagon_type]
  if not wagon then return nil end
  local q = prototypes.quality[state.wagon_quality or "normal"]
  if wagon.type == "fluid-wagon" then return wagon.get_fluid_capacity(q) end
  if wagon.type == "cargo-wagon" then return wagon.get_inventory_size(defines.inventory.cargo_wagon, q) end
end

-- Used and total room of one probe's buffer for a category. It tracks no single
-- good, so the circuit signals cannot answer: items count occupied SLOTS (a part
-- stack is a used slot), fluids count any fluid against the tank capacity.
function BUF.cat_read(state, probe, scan)
  local used, total = 0, 0
  local bufs = scan and scan.buffers[probe.unit_number] or BUF.of_probe(state, probe)
  for _, e in pairs(bufs) do
    local u, t = 0, 0
    if state.kind == KIND.FLUID then
      t = e.prototype.get_fluid_capacity(e.quality)
      for _, amount in pairs(e.get_fluid_contents()) do u = u + amount end
    else
      local inv = e.get_inventory(defines.inventory.chest)
      if inv then
        t = BUF.usable_slots(inv)
        u = t - inv.count_empty_stacks(true, false)
      end
    end
    local k = scan and scan.share[e.unit_number] or 1
    if k > 1 then u, t = u / k, t / k end
    used, total = used + u, total + t
  end
  return used, total
end

-- Per-wagon readiness of a category buffer, counted in slots (fluids: units).
-- Loading: the members stored, mixed, fill a wagon. Unloading: a full wagon of
-- free slots, whatever fills the rest; for fluids a completely empty tank, as no
-- tank takes a second fluid on top of a residue of the first.
function BUF.cat_eval(state, probes, scan, category, loading)
  local cap = BUF.cat_wagon(state)
  local members = loading and CAT.members(category) or nil
  local rows, best_loads, best_idx = {}, nil, nil
  local stored_total, cap_total, i = 0, 0, 0
  for _, probe in pairs(probes or {}) do
    if probe.valid then
      i = i + 1
      local used, total = BUF.cat_read(state, probe, scan)
      if loading then used = BUF.cat_stock(state, probe, members) end
      local loads = 0
      if cap and cap > 0 then
        if loading then
          loads = math.floor(used / cap)
        elseif state.kind == KIND.FLUID then
          loads = (used <= 0) and math.floor(total / cap) or 0
        else
          loads = math.floor((total - used) / cap)
        end
        if loads < 0 then loads = 0 end
      end
      rows[i] = { stored = used, capacity = total, loads = loads }
      stored_total = stored_total + used
      cap_total    = cap_total + total
      if best_loads == nil or loads < best_loads then best_loads = loads; best_idx = i end
    end
  end
  return {
    cap = cap, rows = rows, bottleneck_idx = best_idx, raw = best_loads or 0,
    stored_total = stored_total, cap_total = cap_total, slots = state.kind ~= KIND.FLUID,
  }
end

-- Every quality an item signal can carry. Prototypes are fixed for the session,
-- so the list is built once.
function BUF.qualities()
  if not BUF.quality_names then
    local names = {}
    -- No filter on `hidden`: without the Quality mod, "normal" itself is hidden.
    for name in pairs(prototypes.quality) do names[#names + 1] = name end
    BUF.quality_names = names
  end
  return BUF.quality_names
end

-- Amount of `icon` stored in a probe's input network (summed across qualities).
-- get_signal, not net.signals: the latter copies the network's whole signal list
-- into a new Lua table on every read, which is what a wide network makes costly.
local function probe_stored(state, probe, icon)
  if not icon then return 0 end
  local is_fluid = (state.kind == KIND.FLUID)
  -- get_signal raises on a name the current mod set does not know.
  if not (is_fluid and prototypes.fluid[icon] or prototypes.item[icon]) then return 0 end
  local stored = 0
  for _, cid in pairs({ W.combinator_input_red, W.combinator_input_green }) do
    local net = probe.get_circuit_network(cid)
    if net then
      if is_fluid then
        stored = stored + net.get_signal({ type = "fluid", name = icon })
      else
        for _, q in pairs(BUF.qualities()) do
          stored = stored + net.get_signal({ type = "item", name = icon, quality = q })
        end
      end
    end
  end
  return stored
end

-- Stored + buffer capacity of one probe for a given good (capacity in that
-- good's units). Generalises the old read_probe to an arbitrary good.
local function read_probe_good(state, probe, icon, scan)
  local stored = probe_stored(state, probe, icon)
  local units  = BUF.units(state, probe, scan)
  local capacity
  if state.kind == KIND.FLUID then
    capacity = units
  else
    local item = icon and prototypes.item[icon]
    capacity = item and (units * item.stack_size) or 0
  end
  return stored, capacity
end

local function read_probe(state, probe, scan)
  return read_probe_good(state, probe, state.icon, scan)
end

-- Members of a category stored behind one probe, read from its signals: in
-- stacks for items (a wagon is counted in slots), in units for fluids.
function BUF.cat_stock(state, probe, members)
  local n = 0
  for _, name in pairs(members) do
    local amount = probe_stored(state, probe, name)
    if amount > 0 then
      if state.kind == KIND.FLUID then
        n = n + amount
      else
        n = n + amount / prototypes.item[name].stack_size
      end
    end
  end
  return n
end

--- Evaluate every wagon. Returns { cap, rows = { {stored,capacity,loads} }, bottleneck_idx, raw }.
local function evaluate(state)
  local cat = BUF.category(state)
  if cat then
    return BUF.cat_eval(state, state.probes, BUF.scan(state, state.probes), cat,
                        state.direction == DIRECTION.LOAD)
  end
  -- Category mode with no category picked yet tracks nothing.
  if state.cat_mode and not is_multi(state) then state.icon = nil end
  local cap = per_wagon_capacity(state)
  local rows, best_loads, best_idx = {}, nil, nil
  local stored_total, cap_total = 0, 0
  -- One chest wired to two bay probes is one chest serving two wagons: each bay
  -- owns half of it, or both would count the same slots as their own.
  local scan = BUF.scan(state, state.probes)
  local i = 0
  for _, probe in pairs(state.probes) do
    if probe.valid then
      i = i + 1
      local stored, capacity = read_probe(state, probe, scan)
      local loads = 0
      if cap and cap > 0 then
        if state.direction == DIRECTION.LOAD then
          loads = math.floor(stored / cap)
        else
          loads = math.floor((capacity - stored) / cap)
        end
        if loads < 0 then loads = 0 end
      end
      rows[i] = { stored = stored, capacity = capacity, loads = loads }
      stored_total = stored_total + stored
      cap_total    = cap_total + capacity
      if best_loads == nil or loads < best_loads then best_loads = loads; best_idx = i end
    end
  end
  return {
    cap = cap, rows = rows, bottleneck_idx = best_idx, raw = best_loads or 0,
    stored_total = stored_total, cap_total = cap_total,
  }
end

-- === Multi-resource evaluation =============================================
-- For every tracked good, per wagon: LOAD -> ship once a FULL wagon of the good
-- has accumulated; UNLOAD -> request once there's room for a FULL wagon. A train
-- is mono-resource so the unit is a whole wagon (no ÷M - that under-filled/over-
-- called trains). Because the buffer is SHARED, "free room" is the bay's real
-- free SLOTS (all goods counted), not (this-good-capacity - this-good-stored).
local function evaluate_multi(state)
  local goods   = state.goods or {}
  local m       = #goods
  local is_item = (state.kind == KIND.ITEM)

  -- A chest wired to two bay probes serves two wagons, so each bay owns only its
  -- fraction of it.
  local scan = BUF.scan(state, state.probes)
  local probe_units = {}
  for _, probe in pairs(state.probes) do
    if probe.valid then
      probe_units[#probe_units + 1] = { probe = probe, units = BUF.units(state, probe, scan) }
    end
  end
  local nprobes = #probe_units

  -- Per bay: each good's stored amount (read once) + the real free slot count
  -- (items) after ALL goods are accounted for.
  local bay_stored, bay_free = {}, {}
  for wi, pu in ipairs(probe_units) do
    bay_stored[wi] = {}
    local occupied = 0
    for gi, g in ipairs(goods) do
      local s = probe_stored(state, pu.probe, g.name)
      bay_stored[wi][gi] = s
      if is_item then
        local it = prototypes.item[g.name]
        if it and it.stack_size > 0 then occupied = occupied + math.ceil(s / it.stack_size) end
      end
    end
    bay_free[wi] = math.max(0, pu.units - occupied)
  end

  local per_good = {}
  for gi, g in ipairs(goods) do
    local icon = g.name
    local cap  = per_wagon_capacity_for(state, icon, 1)  -- a full wagon of this good
    local item = is_item and prototypes.item[icon] or nil
    local wagon_slots = (item and cap and item.stack_size > 0) and (cap / item.stack_size) or nil
    local rows, min_loads = {}, nil
    local stored_total, cap_total = 0, 0
    for wi, pu in ipairs(probe_units) do
      local stored = bay_stored[wi][gi]
      -- Generic probes cannot be pinned to a resource, so the bay's slots are not
      -- attributable: with M goods sharing one bay, each good's SHARE of it is
      -- slots / M. Giving every good the whole bay counted the same space M times
      -- and made every buffer look emptier than it is (the fill the dispatch reads).
      -- Fluids are never split: a fluid wagon carries one fluid, and a tank holds
      -- one fluid, so a fluid bay is de facto dedicated.
      local own_units = (state.kind == KIND.FLUID) and pu.units
                        or (m > 1 and (pu.units / m) or pu.units)
      local capacity = (state.kind == KIND.FLUID) and own_units
                        or (item and own_units * item.stack_size or 0)
      local loads = 0
      if cap and cap > 0 then
        if state.direction == DIRECTION.LOAD then
          loads = math.floor(stored / cap)
        elseif is_item and wagon_slots then
          loads = math.floor(bay_free[wi] / wagon_slots)  -- room for N full wagons (shared slots)
        else
          loads = math.floor((capacity - stored) / cap)   -- fluids: own tank, not shared
        end
        if loads < 0 then loads = 0 end
      end
      rows[wi] = { stored = stored, capacity = capacity, loads = loads }
      stored_total = stored_total + stored
      cap_total    = cap_total + capacity
      if min_loads == nil or loads < min_loads then min_loads = loads end
    end
    if nprobes == 0 then min_loads = 0 end
    local temp = (state.kind == KIND.FLUID) and g.temperature or nil
    per_good[gi] = {
      key = TEMP.key(icon, temp), icon = icon, quality = g.quality, temperature = temp, cap = cap, rows = rows,
      ready_loads = min_loads or 0, ready = (min_loads or 0) >= 1,
      stored_total = stored_total, cap_total = cap_total,
    }
  end
  return { m = m, per_good = per_good, nprobes = nprobes }
end

-- === Typed-probe evaluation (independent buffer) ===========================
-- Each typed probe pins ONE resource. Per resource: its wagons are its typed
-- probes (so train length varies per resource), each a FULL wagon (no ÷M). The
-- goods list is DERIVED from the wired typed probes (sorted by name so the good
-- indices stay stable across passes).
local function evaluate_typed(state)
  local groups, order = {}, {}
  local main_fluid = (state.kind == KIND.FLUID)
  for _, probe in pairs(state.typed_probes or {}) do
    if probe.valid then
      local r = storage.typed[probe.unit_number]
      -- A probe pinned to a category is one block for the dispatch: its buffer is
      -- the category's, whatever goods sit in it.
      local c = r and CAT.get(r.category)
      local temp = (not c) and r and r.fluid and r.temperature or nil
      local key = (c and c.kind == state.kind) and ("category:" .. c.id)
                  or (r and r.name and TEMP.key(r.name, temp))
      -- only probes whose pinned kind matches the main's Type (a leftover from a
      -- different Type is ignored, not misread -> reactivates if you switch back)
      if key and ((r.fluid and true or false) == main_fluid) then
        local g = groups[key]
        if not g then
          g = { icon = (not c) and r.name or nil, quality = r.quality or "normal",
                temperature = temp, category = c and c.id or nil, probes = {} }
          groups[key] = g
          order[#order + 1] = key
        end
        table.insert(g.probes, probe)
      end
    end
  end
  table.sort(order)

  -- Counted over EVERY wired typed probe, not just one resource's: the case this
  -- guards against is one chest wired to both the iron probe and the coal probe.
  -- Each then owns half of it, so the shared slots are not promised twice.
  local scan = BUF.scan(state, state.typed_probes)

  local per_good = {}
  for gi, key in ipairs(order) do
    local g    = groups[key]
    if g.category then
      local ev = BUF.cat_eval(state, g.probes, scan, g.category, false)
      per_good[gi] = {
        key = key, category = g.category, cap = ev.cap, rows = ev.rows, slots = ev.slots,
        ready_loads = ev.raw, ready = ev.raw >= 1,
        stored_total = ev.stored_total, cap_total = ev.cap_total,
      }
      goto next_good
    end
    local icon = g.icon
    local cap  = per_wagon_capacity_for(state, icon, 1)  -- full wagon, no ÷M
    local item = (state.kind == KIND.ITEM) and prototypes.item[icon] or nil
    local rows, min_loads = {}, nil
    local stored_total, cap_total = 0, 0
    for wi, probe in ipairs(g.probes) do
      local stored   = probe_stored(state, probe, icon)
      local units    = BUF.units(state, probe, scan)
      local capacity = (state.kind == KIND.FLUID) and units or (item and units * item.stack_size or 0)
      local loads = 0
      if cap and cap > 0 then
        if state.direction == DIRECTION.LOAD then
          loads = math.floor(stored / cap)
        else
          loads = math.floor((capacity - stored) / cap)
        end
        if loads < 0 then loads = 0 end
      end
      rows[wi] = { stored = stored, capacity = capacity, loads = loads }
      stored_total = stored_total + stored
      cap_total    = cap_total + capacity
      if min_loads == nil or loads < min_loads then min_loads = loads end
    end
    per_good[gi] = {
      icon = icon, quality = g.quality, temperature = g.temperature, cap = cap, rows = rows,
      ready_loads = min_loads or 0, ready = (min_loads or 0) >= 1,
      stored_total = stored_total, cap_total = cap_total, key = key,
    }
    ::next_good::
  end
  return { m = #order, per_good = per_good, nprobes = #(state.typed_probes or {}), typed = true, keys = order }
end

-- A train currently stopped at any wired stop (nil if the quay is empty).
local function stopped_train(state)
  for _, stop in pairs(state.stops or {}) do
    if stop.valid then
      local t = stop.get_stopped_train()
      if t and t.valid then return t end
    end
  end
  return nil
end

-- === Arrival history =======================================================
-- Newest first. 10 is what the monitor shows; keeping more would grow every
-- save file for rows nothing reads.
local HISTORY_MAX = 10

-- Record one line per train that PRESENTS ITSELF at the quay, tagged with the
-- resource being requested at that moment. Deduplicated on the train id: the
-- tick loop sees the same stopped train for as long as it sits there, and only
-- its arrival is an event. `icon`/`quality` are captured by the caller because
-- the multi module releases its active request the moment the train lands.
local function record_arrival(state, icon, quality, category, temperature)
  local train = stopped_train(state)
  if not train then
    state.seen_train_id = nil
    return
  end
  if train.id == state.seen_train_id then return end
  state.seen_train_id = train.id
  table.insert(state.history, 1, {
    tick = game.tick, icon = icon, quality = quality, category = category,
    fluid = (state.kind == KIND.FLUID) or nil, temperature = temperature,
  })
  for i = #state.history, HISTORY_MAX + 1, -1 do state.history[i] = nil end
end

-- How many trains are already heading here (this stop is their goal/waypoint),
-- the train sitting at the quay included. Summed over every wired stop.
-- `trains_count` is readable with no control behaviour, so this works on a stop
-- the module does not drive.
local function inbound_trains(state)
  local n = 0
  for _, stop in pairs(state.stops or {}) do
    if stop.valid then n = n + (stop.trains_count or 0) end
  end
  return n
end

-- Emptiness of a tracked good's buffer, 0..1 (1 = nothing left). The multi module
-- only ever UNLOADS -- it requests inbound resources -- so "the one that is most
-- missing" is the emptiest buffer. Compared as a RATIO, not as a raw shortfall:
-- a resource with a small buffer must not be starved by one with a huge buffer.
local function good_deficit(info)
  local capt = info.cap_total or 0
  if capt <= 0 then return 0 end
  local fill = (info.stored_total or 0) / capt
  if fill < 0 then fill = 0 elseif fill > 1 then fill = 1 end
  return 1 - fill
end

-- The incumbent keeps the station unless a challenger is clearly emptier. Without
-- this, two goods sitting a fraction of a percent apart would trade the station
-- name every pass.
local DEFICIT_MARGIN = 0.05

-- Demand-driven dispatch: request the resource that is MISSING THE MOST, not the
-- one that asked first. A FIFO queue ordered by age of request would call coal
-- while iron is emptier -- the order a need appeared says nothing about which need
-- is now the most urgent.
--
-- The choice is re-evaluated continuously, but FROZEN as soon as a train is
-- heading here: retargeting the stop mid-journey would send that train to fetch
-- something else, or strand it. It thaws when the quay clears and no train is
-- inbound. Returns the active good index, or nil.
local function dispatch_demand(state, em)
  local pg = em.per_good

  -- guard: a stale active index (goods list shrank via edit/paste) would never
  -- clear and would deadlock the dispatch -> drop it.
  if state.active_request and not pg[state.active_request] then
    state.active_request = nil
  end

  -- By good name (indices shift when the goods list is edited): when each good
  -- last had a train arrive, to break ties, and until when a good whose request
  -- went unanswered is set aside.
  state.served_at  = state.served_at or {}
  state.skip_until = state.skip_until or {}

  -- Release the committed good once its train ARRIVES (rename-on-arrival), and
  -- keep it as `last_served` while that train is still unloading, so we never
  -- re-request what is being delivered right now.
  local train = stopped_train(state)
  if train then
    if state.active_request and train.id ~= state.released_train_id then
      state.released_train_id = train.id
      state.last_served       = state.active_request
      state.served_at[pg[state.active_request].key] = game.tick
      state.active_request    = nil
    end
  else
    state.released_train_id = nil
    state.last_served       = nil
  end

  local inbound = inbound_trains(state)
  local previous = state.active_request

  -- A request no train has answered for 30 s is given up: no train for that good
  -- is free, and holding the stop for it would idle the trains of every other
  -- good. The good is then set aside for 30 s, or the next pass would hand the
  -- stop straight back to it whenever it is clearly the emptiest.
  local stalled
  if previous and inbound == 0 and state.request_since
     and game.tick - state.request_since >= 1800 then
    stalled = previous
    state.skip_until[pg[previous].key] = game.tick + 1800
  end
  local function set_aside(gi)
    local t = state.skip_until[pg[gi].key]
    return t ~= nil and game.tick < t
  end

  -- Best = emptiest eligible buffer; among equally empty ones, the good served
  -- longest ago, so that with every buffer empty no good is starved. `ready`
  -- still gates eligibility: there is room for a full wagon. Goods set aside
  -- only count when nothing else is eligible.
  local function served(gi) return state.served_at[pg[gi].key] or -1 end
  local best_gi, best_def = nil, nil
  for pass = 1, 2 do
    for gi, info in ipairs(pg) do
      if info.ready and gi ~= state.last_served and (pass == 2 or not set_aside(gi)) then
        local def = good_deficit(info)
        if best_def == nil or def > best_def
           or (def == best_def and served(gi) < served(best_gi)) then
          best_gi, best_def = gi, def
        end
      end
    end
    if best_gi then break end
  end

  if inbound > 0 then
    -- A train is already on its way (or at the quay): keep the current target.
    state.request_queue = {}
    state.request_since = game.tick
    return state.active_request
  end

  if stalled or (state.active_request and set_aside(state.active_request)) then
    -- The current good is set aside: take the best of the others (or, if there is
    -- nothing else, the set-aside good itself, which the second pass allowed).
    state.active_request = best_gi or stalled
  elseif state.active_request then
    -- Switch only if the challenger is clearly emptier than the incumbent, and
    -- only while nothing is inbound (checked just above).
    local cur = pg[state.active_request]
    local cur_def = cur and good_deficit(cur) or -1
    if not (cur and cur.ready) then
      state.active_request = best_gi
    elseif best_gi and best_def > cur_def + DEFICIT_MARGIN then
      state.active_request = best_gi
    end
  else
    state.active_request = best_gi
  end
  if state.active_request ~= previous or stalled then state.request_since = game.tick end

  -- The monitor shows what is waiting behind the active request: every other
  -- eligible good, emptiest first. Purely informational now -- the next pick is
  -- recomputed from live fills, never popped from this list.
  local waiting = {}
  for gi, info in ipairs(pg) do
    if info.ready and gi ~= state.active_request and gi ~= state.last_served then
      waiting[#waiting + 1] = gi
    end
  end
  table.sort(waiting, function(a, b)
    local da, db = good_deficit(pg[a]), good_deficit(pg[b])
    if da == db then return a < b end  -- stable: index breaks the tie
    return da > db
  end)
  state.request_queue = waiting

  return state.active_request
end

-- === Enable gate ("active si condition") ===================================
-- Reads the named signal from the main's own circuit network (red+green summed)
-- and compares it to a constant or a second signal. While the condition is
-- false the module requests 0 trains. Applies to BOTH modules.
local function read_signal_on_main(state, sig)
  if not sig then return 0 end
  local total = 0
  for _, cid in pairs({ W.circuit_red, W.circuit_green }) do
    local net = state.entity.get_circuit_network(cid)
    if net then total = total + net.get_signal(sig) end
  end
  return total
end

local function gate_open(state)
  if not state.gate_enabled then return true end
  if not state.gate_signal then return true end  -- misconfigured: don't block
  local lhs = read_signal_on_main(state, state.gate_signal)
  local rhs = state.gate_constant or 0  -- right operand: constant only
  local op = state.gate_op or "<"
  if     op == "<"  then return lhs <  rhs
  elseif op == ">"  then return lhs >  rhs
  elseif op == "="  then return lhs == rhs
  elseif op == ">=" then return lhs >= rhs
  elseif op == "<=" then return lhs <= rhs
  elseif op == "!=" then return lhs ~= rhs end
  return true
end

-- Priority value: band base (by level) + position within the 50-wide band from
-- the station fill ratio. Unloading: emptier -> higher (served first). Loading:
-- fuller -> higher. Higher Factorio priority = preferred destination.
local function compute_priority(state)
  local base = PRIORITY_BANDS[state.priority_level or "medium"] or 100
  local eval = state.eval
  local ratio = 0
  if eval and eval.cap_total and eval.cap_total > 0 then
    local fill = eval.stored_total / eval.cap_total
    if fill < 0 then fill = 0 elseif fill > 1 then fill = 1 end
    ratio = (state.direction == DIRECTION.LOAD) and fill or (1 - fill)
  end
  local p = base + math.floor(ratio * 49 + 0.5)
  if p < 0 then p = 0 elseif p > 255 then p = 255 end
  return p
end

-- ===========================================================================
-- In-world overlay (alt-mode)
-- ===========================================================================
-- The main is a constant-combinator, so vanilla alt-mode would only show its
-- bare output signals ("L" = train limit, "P" = priority). We hide that
-- (hide-alt-info flag, data.lua) and draw our own: the tracked resource icon
-- and a load/unload arrow, both only_in_alt_mode. Sprites are (re)built only
-- when the desired picture changes (ov_sig), so the per-tick refresh is cheap.
-- Overlay layout (tile offsets relative to the entity centre; +y is DOWN).
-- Tweak these four to reposition/resize the whole badge.
local OV_Y     = -0.38   -- lift the badge above the body centre (negative = up)
local OV_DX    = 0.32    -- half the gap between the two icons (smaller = closer)
local OV_SCALE = 0.42    -- icon size (x_scale = y_scale)
local OV_BG    = "utility/entity_info_dark_background"

local function clear_overlay(state)
  if state.ov_bg    and state.ov_bg.valid    then state.ov_bg.destroy()    end
  if state.ov_icon  and state.ov_icon.valid  then state.ov_icon.destroy()  end
  if state.ov_arrow and state.ov_arrow.valid then state.ov_arrow.destroy() end
  state.ov_bg, state.ov_icon, state.ov_arrow = nil, nil, nil
end

local function update_overlay(state)
  local e = state.entity
  if not (e and e.valid) then return end

  -- Tracked resource. state.icon holds the active good; a multi module clears it
  -- while idle between FIFO dispatches, so fall back to its first configured good
  -- (state.kind is the multi's type) — the badge should never lose its resource.
  local icon_name = state.icon
  if not icon_name and is_multi(state) then
    -- generic multi keeps its goods in state.goods; the typed multi derives them
    -- from the wired probes (eval_multi.per_good). Prefer whichever is populated.
    local g = (state.goods or {})[1]
    if g and g.name then
      icon_name = g.name
    else
      local pg = state.eval_multi and state.eval_multi.per_good
      icon_name = pg and pg[1] and pg[1].icon or nil
    end
  end
  -- Guard the path: another mod could have removed the prototype.
  local icon_sprite
  local cat = BUF.category(state)
  if not cat and is_multi(state) and not icon_name then
    local pg = state.eval_multi and state.eval_multi.per_good
    cat = pg and pg[1] and pg[1].category or nil
  end
  if cat then
    icon_sprite = CAT.sprite(cat)
  elseif icon_name then
    local path = (state.kind == KIND.FLUID) and ("fluid/" .. icon_name)
                                             or  ("item/"  .. icon_name)
    if helpers.is_valid_sprite_path(path) then icon_sprite = path end
  end
  local arrow_sprite = (state.direction == DIRECTION.UNLOAD)
    and "virtual-signal/stc2-unload" or "virtual-signal/stc2-load"

  -- Only rebuild when the picture actually changed. The layout constants are
  -- part of the signature too, so tweaking them (+ /reload) forces a redraw
  -- even though the resource/direction are unchanged.
  local sig = table.concat({ icon_sprite or "-", arrow_sprite,
    OV_Y, OV_DX, OV_SCALE, OV_BG }, "|")
  if sig == state.ov_sig and state.ov_arrow and state.ov_arrow.valid then return end
  state.ov_sig = sig
  clear_overlay(state)

  local surface = e.surface
  -- Dark pill behind the icons (same style as the vanilla alt-info background).
  -- Drawn first so the icons sit on top of it within the same render layer.
  if helpers.is_valid_sprite_path(OV_BG) then
    state.ov_bg = rendering.draw_sprite({
      sprite = OV_BG, surface = surface,
      target = { entity = e, offset = { 0, OV_Y } },
      x_scale = 1.15, y_scale = 0.72,
      render_layer = "entity-info-icon", only_in_alt_mode = true,
    })
  end
  -- Resource icon on the LEFT, load/unload arrow on the RIGHT, tightly grouped.
  if icon_sprite then
    state.ov_icon = rendering.draw_sprite({
      sprite = icon_sprite, surface = surface,
      target = { entity = e, offset = { -OV_DX, OV_Y } },
      x_scale = OV_SCALE, y_scale = OV_SCALE,
      render_layer = "entity-info-icon", only_in_alt_mode = true,
    })
  end
  state.ov_arrow = rendering.draw_sprite({
    sprite = arrow_sprite, surface = surface,
    target = { entity = e, offset = { OV_DX, OV_Y } },
    x_scale = OV_SCALE, y_scale = OV_SCALE,
    render_layer = "entity-info-icon", only_in_alt_mode = true,
  })
end

-- ===========================================================================
-- Output + station driving
-- ===========================================================================
-- Signature of a signal, nil-safe, for the "already written" checks below.
function BUF.signal_key(s)
  if not s then return "-" end
  return tostring(s.type) .. ":" .. tostring(s.name) .. ":" .. tostring(s.quality or "normal")
end

-- The slots are rewritten only when what they would hold changes (state.out_sig):
-- the module refreshes once a second and the output is almost always the same.
-- Anything that may alter the slots behind the module's back clears out_sig.
local function write_output(state)
  local call = (type(state.trains_call) == "number") and state.trains_call or nil
  local prio = (state.link_priority and type(state.current_priority) == "number") and state.current_priority or nil
  local sig = tostring(call) .. "|" .. BUF.signal_key(state.output_signal) .. "|"
    .. tostring(prio) .. "|" .. BUF.signal_key(state.priority_output_signal)
  if sig ~= state.out_sig then
    local cb = state.entity.get_or_create_control_behavior()
    if not cb then return end
    local section = (cb.sections_count == 0) and cb.add_section() or cb.get_section(1)
    section.clear_slot(1)
    section.clear_slot(2)
    if call then
      local s = state.output_signal
      -- A logistic-section slot needs a quality-pinned (trivial) filter to carry a
      -- non-zero count; normalize here so states saved before this fix also work.
      local value = { type = s.type or "item", name = s.name, quality = s.quality or "normal" }
      section.set_slot(1, { value = value, min = call })
    end
    if prio then
      local p = state.priority_output_signal
      local pv = { type = p.type or "virtual", name = p.name, quality = p.quality or "normal" }
      section.set_slot(2, { value = pv, min = prio })
    end
    state.out_sig = sig
  end
  update_overlay(state)  -- keep the alt-mode overlay in sync with resource/direction
end

-- Store the tracked good as a signal in an INACTIVE section (#2) of the main.
-- An inactive section emits nothing on the network, but its signals are stored
-- in the entity and the blueprint -> so Factorio's blueprint *parametrization*
-- can substitute the resource. We read it back on build (read_tracked_signal).
local function write_tracked_signal(state)
  local sig = tostring(state.kind) .. "|" .. tostring(state.icon) .. "|" .. tostring(state.icon_quality)
  if sig == state.tracked_sig then return end
  local cb = state.entity.get_or_create_control_behavior()
  if not cb then return end
  state.tracked_sig = sig
  while cb.sections_count < 2 do cb.add_section() end
  local s = cb.get_section(2)
  s.active = false
  s.clear_slot(1)
  -- Only write a good the current mod set still knows about. state.icon can hold a
  -- name from a blueprint parameter or a save made with a different mod set (item
  -- renamed/removed); set_slot on an unknown prototype is an unrecoverable error.
  local is_fluid = (state.kind == KIND.FLUID)
  local known = state.icon and (is_fluid
    and prototypes.fluid[state.icon] ~= nil
    or  prototypes.item[state.icon]  ~= nil)
  if known then
    -- Like write_output: a slot with a non-zero count needs a quality-pinned
    -- (trivial) filter — including fluids, whose signal still carries a quality.
    local value = is_fluid
      and { type = "fluid", name = state.icon, quality = "normal" }
      or  { type = "item", name = state.icon, quality = state.icon_quality or "normal" }
    s.set_slot(1, { value = value, min = 1 })
  end
end

-- Read the tracked good back from section #2 (set by the blueprint, possibly
-- substituted by a parameter) and override the resource in state.
local function read_tracked_signal(state)
  if state.cat_mode then return end
  local cb = state.entity.get_control_behavior()
  if not cb or cb.sections_count < 2 then return end
  local f = cb.get_section(2).get_slot(1)
  local v = f and f.value
  if v and v.name then
    if v.type == "fluid" then
      state.kind = KIND.FLUID; state.icon = v.name; state.icon_quality = "normal"
    else
      state.kind = KIND.ITEM; state.icon = v.name; state.icon_quality = v.quality or "normal"
    end
  end
end

-- The wagon-icon run for the station name (chosen wagon type's icon):
--   name_wagon_count ON  -> one icon per wired probe (so a 1-wagon bay never
--                           shares a name with a 3-wagon bay);
--   name_wagon_count OFF -> exactly one icon.
-- Empty if no wagon type is chosen yet (can't render its icon).
-- How many wagons the CURRENT resource (state.icon) represents in the name:
--   single / generic multi -> the generic probes;
--   typed multi -> the typed probes of that resource (its per-good rows).
local function wagon_count_for(state)
  if is_multi(state) and state.eval_multi and (state.icon or state.active_category) then
    for _, info in ipairs(state.eval_multi.per_good or {}) do
      if (state.active_category and info.category == state.active_category)
         or (not state.active_category and info.icon == state.icon
             and info.temperature == state.active_temperature) then
        return #(info.rows or {})
      end
    end
  end
  return #(state.probes or {})
end

-- The rich-text tag for the wagon icon in the station name. We use the wagon's
-- ITEM tag ([item=...]), not its entity tag ([entity=...]): the two look identical
-- but are different strings, and Factorio's rich-text icon picker (used when a
-- player rebuilds the name by hand for a train interrupt) inserts the ITEM form.
-- Station matching is a byte-for-byte string compare, so writing [item=...] lets a
-- hand-typed interrupt target match the auto-name. Falls back to the entity tag if
-- the prototype has no placement item (shouldn't happen for a rolling-stock).
-- Resolve the wagon's placement item name (so the name uses [item=...], the form
-- the rich-text picker inserts). Several fallbacks because modded wagons (e.g.
-- Nullius) don't all declare items_to_place_this:
--   1. items_to_place_this[1].item  (2.0 field is `.item`, not 1.1's `.name`)
--   2. the mining result item (mineable_properties.products, first type=="item")
--   3. an item sharing the entity's name (Nullius item-with-entity-data does this)
local function wagon_item_name(proto, entity_name)
  local place = proto.items_to_place_this
  if place and place[1] and place[1].item then return place[1].item end
  local mp = proto.mineable_properties
  if mp and mp.products then
    for _, p in ipairs(mp.products) do
      if p.type == "item" and p.name then return p.name end
    end
  end
  if prototypes.item[entity_name] then return entity_name end
  return nil
end

-- Quality suffix for a rich-text tag. Emitted ONLY for a non-normal quality: a
-- normal-quality bay must keep producing the exact pre-quality string, or every
-- station name (and the hand-written interrupts matching it) would change.
local function quality_suffix(quality)
  return (quality and quality ~= "normal") and (",quality=" .. quality) or ""
end

local function wagon_icon_tag(wagon_type, wagon_quality)
  local suffix = quality_suffix(wagon_quality)
  local proto = prototypes.entity[wagon_type]
  if not proto then return "[entity=" .. wagon_type .. suffix .. "]" end
  local item = wagon_item_name(proto, wagon_type)
  return item and ("[item=" .. item .. suffix .. "]")
    or ("[entity=" .. wagon_type .. suffix .. "]")
end

-- Wagon run in the station name. name_wagon_count OFF: a single icon.
-- ON: up to WAGON_ICON_MAX (5) repeated icons — UNCHANGED historical format, so
-- existing stations/interrupts keep matching (STC is already published; we must
-- not break saves). Beyond 5, switch to a compact "icon×N" form: N repeated icons
-- would otherwise overflow the ~200-char backer_name limit and get truncated
-- mid-rich-text-tag (raw "[item=nullius-car…"). Consumers must build the SAME string,
-- quality suffix included (see quality_suffix: emitted for a non-normal quality only).
local WAGON_ICON_MAX = 5
local function wagon_run(state)
  if not state.wagon_type then return "" end
  local tag = wagon_icon_tag(state.wagon_type, state.wagon_quality)
  if not state.name_wagon_count then return tag end
  local n = wagon_count_for(state)
  if n <= 0 then return "" end
  if n <= WAGON_ICON_MAX then return string.rep(tag, n) end
  return tag .. "×" .. n
end

-- Build the train-stop name. The arrow colour AND its position relative to the
-- wagon icons encode the direction:
--   loading   -> "[good] [green-arrow][wagon][wagon]..."  (good flows INTO the wagons)
--   unloading -> "[good] [wagon][wagon]...[red-arrow]"     (good flows OUT of the wagons)
-- A category replaces the good with "[category marker][category icon]", on both
-- sides, so its providers and requesters share one name. nil when there is
-- nothing to name the stop after.
local function build_station_name(state)
  local is_fluid = (state.kind == KIND.FLUID)
  local cat = BUF.category(state)
  local icon_tag
  if cat then
    icon_tag = CAT.tag(cat)
  elseif state.icon then
    icon_tag = is_fluid and ("[fluid=" .. state.icon .. "]" .. TEMP.tag(BUF.temperature(state)))
      or ("[item=" .. state.icon .. quality_suffix(state.icon_quality) .. "]")
  end
  if not icon_tag then return nil end
  local wagons   = wagon_run(state)
  -- storage flag: the warehouse icon sits right after the good (forming a
  -- "this good, storage variant" group), marking BOTH the evacuation source
  -- (loading) and the storage depot (unloading). The arrow+wagons run is unchanged.
  -- A category station is never a storage one.
  local store = (state.storage and not cat) and "[virtual-signal=stc2-storage]" or ""
  if state.direction == DIRECTION.LOAD then
    return icon_tag .. store .. "[virtual-signal=stc2-load]" .. wagons
  else
    return icon_tag .. store .. wagons .. "[virtual-signal=stc2-unload]"
  end
end

-- Several stops on one main share its trains: a wire carries one value to every
-- stop, so each would call the full count. The limits are written on the stops
-- instead. Trains already bound to a stop keep their place, the rest go one per
-- stop before any stop gets a second. The single module's max is per stop.
-- nil when there is a single stop.
function BUF.split_limits(state)
  local list = {}
  for _, stop in pairs(state.stops or {}) do
    if stop.valid then list[#list + 1] = stop end
  end
  if #list < 2 then return nil end
  table.sort(list, function(a, b) return a.unit_number < b.unit_number end)
  local cap = (not is_multi(state) and (state.max_trains or -1) >= 0) and state.max_trains or math.huge
  local left = math.max(0, state.trains_call or 0)
  local lim = {}
  for i, stop in ipairs(list) do
    lim[i] = math.min(stop.trains_count, left, cap)
    left = left - lim[i]
  end
  while left > 0 do
    local low, next_low, at = math.huge, math.huge, {}
    for i = 1, #list do
      if lim[i] < low then
        next_low, low, at = low, lim[i], { i }
      elseif lim[i] == low then
        at[#at + 1] = i
      elseif lim[i] < next_low then
        next_low = lim[i]
      end
    end
    local step = math.min(next_low - low, math.floor(left / #at))
    if step == 0 then
      for k = 1, left do lim[at[k]] = lim[at[k]] + 1 end
      left = 0
    else
      for _, i in ipairs(at) do lim[i] = lim[i] + step end
      left = left - step * #at
    end
  end
  local out = {}
  for i, stop in ipairs(list) do out[stop.unit_number] = lim[i] end
  return out
end

-- How many stops share the single module's max: all of them while it drives
-- their limits, otherwise the max caps its one output signal.
function BUF.driven_stops(state)
  if not state.link_train_count then return 1 end
  local n = 0
  for _, stop in pairs(state.stops or {}) do
    if stop.valid then n = n + 1 end
  end
  return math.max(1, n)
end

-- A stop whose limit this main wrote and no longer writes (unwired, back to a
-- single stop, link turned off, main removed) gets its own limit back and reads
-- the wire again, as a stop left by a main always did.
function BUF.release_split(state, keep)
  for un, stop in pairs(state.split_stops or {}) do
    if not (keep and keep[un]) then
      if stop.valid then
        stop.trains_limit = nil
        local cb = stop.get_control_behavior()
        if cb then cb.set_trains_limit = true end
      end
      state.split_stops[un] = nil
    end
  end
end

-- Each property is written only when the stop does not already hold it. Reading
-- back (rather than caching) keeps a stop the player edited by hand corrected on
-- the next pass, and a rename raises on_entity_renamed for every mod listening.
local function drive_station(state)
  local name = state.train_stop_name and build_station_name(state) or nil
  local limit = state.link_train_count and true or false
  local prio  = state.link_priority and true or false
  local split = limit and BUF.split_limits(state) or nil
  BUF.release_split(state, split)
  if split then state.split_stops = state.split_stops or {} end
  for _, stop in pairs(state.stops or {}) do
    if stop.valid then
      local cb = stop.get_or_create_control_behavior()
      if cb then
        if name and stop.backer_name ~= name then stop.backer_name = name end
        local by_wire = limit and not split
        if cb.set_trains_limit ~= by_wire then cb.set_trains_limit = by_wire end
        if split then
          local n = split[stop.unit_number]
          if stop.trains_limit ~= n then stop.trains_limit = n end
          state.split_stops[stop.unit_number] = stop
        elseif limit and BUF.signal_key(cb.trains_limit_signal) ~= BUF.signal_key(state.output_signal) then
          cb.trains_limit_signal = state.output_signal
        end
        if cb.set_priority ~= prio then cb.set_priority = prio end
        if prio and BUF.signal_key(cb.priority_signal) ~= BUF.signal_key(state.priority_output_signal) then
          cb.priority_signal = state.priority_output_signal
        end
      end
    end
  end
end

-- Empty eval/eval_multi shells used when a module is in an error/idle state.
local function blank_eval() return { cap = nil, rows = {}, raw = 0, stored_total = 0, cap_total = 0 } end

local function refresh(state)
  if not (state.entity and state.entity.valid) then return end
  discover(state)
  state.error = nil
  local has_gen   = #(state.probes or {}) > 0
  local has_typed = #(state.typed_probes or {}) > 0

  -- Power first: a dead brain can't compute anything. The hidden tap draws the
  -- main's power (and paints the vanilla no-electricity icon on it); the probes
  -- are electric on their own. Either one out -> report and request 0 trains
  -- (the L=0 output still reaches the stop, so no train gets called).
  local power = ensure_power(state)
  if power and power.energy == 0 then
    state.error = "no-power"
    state.eval, state.eval_multi = blank_eval(), { per_good = {} }
    state.trains_call = 0
    write_output(state); drive_station(state)
    return
  end
  if probes_unpowered(state) then
    state.error = "probe-no-power"
    state.eval, state.eval_multi = blank_eval(), { per_good = {} }
    state.trains_call = 0
    write_output(state); drive_station(state)
    return
  end

  -- A wired stop shared with another main: both mains flag the error, request
  -- 0 trains and DON'T drive the stop (renaming/limiting it from two brains at
  -- once is the very fight we're preventing).
  if state.conflict then
    state.error = "stop-conflict"
    state.eval, state.eval_multi = blank_eval(), { per_good = {} }
    state.trains_call = 0
    BUF.release_split(state, nil)
    write_output(state)
    return
  end

  if is_multi(state) then
    -- The multi module always drives the stop by name + train-limit (L is 0/1),
    -- and only ever UNLOADS (it requests inbound resources).
    state.direction        = DIRECTION.UNLOAD
    state.train_stop_name  = true
    state.link_train_count = true
    state.name_wagon_count = (state.name_wagon_count ~= false)

    -- Probe types are mutually exclusive on the multi module.
    if has_gen and has_typed then
      state.error = "mix"
      state.eval, state.eval_multi = blank_eval(), { per_good = {} }
      state.trains_call = 0
      write_output(state); drive_station(state)
      return
    end

    local typed_mode = has_typed
    state.typed_mode = typed_mode
    local em = typed_mode and evaluate_typed(state) or evaluate_multi(state)
    -- Typed goods are derived from the wired probes; if that set changes, the
    -- FIFO indices are stale -> reset the dispatch.
    if typed_mode then
      local sig = table.concat(em.keys or {}, ",")
      if sig ~= state.typed_sig then
        state.request_queue, state.active_request, state.released_train_id = {}, nil, nil
        state.typed_sig = sig
      end
    end
    state.eval_multi = em
    -- Capture the requested resource BEFORE dispatch: a train landing releases the
    -- active request in the same pass, so afterwards there is nothing left to tag
    -- the arrival with.
    local requested = state.active_request and em.per_good[state.active_request] or nil
    record_arrival(state, requested and requested.icon, requested and requested.quality,
                   requested and requested.category, requested and requested.temperature)
    local active = dispatch_demand(state, em)
    if active and em.per_good[active] then
      local info = em.per_good[active]
      state.icon            = info.icon
      state.icon_quality    = info.quality or "normal"
      state.active_category = info.category
      state.active_temperature = info.temperature
      state.eval = { cap = info.cap, rows = info.rows, raw = info.ready_loads,
                     stored_total = info.stored_total, cap_total = info.cap_total }
      state.trains_call = 1
    else
      state.icon = nil  -- nothing active -> don't leave a stale good for the name
      state.active_category = nil
      state.active_temperature = nil
      state.eval = blank_eval()
      state.trains_call = 0
    end
    if not gate_open(state) then state.trains_call = 0 end
    state.current_priority = compute_priority(state)

    write_output(state)
    drive_station(state)
    return
  end

  -- Single module: typed probes are not supported here.
  if has_typed then
    state.error = "typed-on-single"
    state.eval = blank_eval()
    state.trains_call = 0
    write_output(state); write_tracked_signal(state); drive_station(state)
    return
  end

  local eval = evaluate(state)
  state.eval = eval
  if BUF.category(state) then
    record_arrival(state, nil, nil, state.category)
  else
    record_arrival(state, state.icon, state.icon_quality, nil, BUF.temperature(state))
  end

  local trains = eval.raw
  if state.max_trains and state.max_trains ~= -1 then trains = math.min(trains, state.max_trains * BUF.driven_stops(state)) end
  if not gate_open(state) then trains = 0 end
  state.trains_call = trains
  state.current_priority = compute_priority(state)

  write_output(state)
  write_tracked_signal(state)
  drive_station(state)
end

-- ===========================================================================
-- Public model export (remote interface)
-- ---------------------------------------------------------------------------
-- Exposes the distinct train "shapes" a main describes, for other mods (Train
-- Foundry) to reconstruct a matching schedule. A shape is the tuple that decides
-- a station name segment: (kind, wagon_type, wagon_quality, wagon count, group).
-- The RESOURCE is deliberately NOT part of a shape: consumers pick it themselves.
--
-- The "group" is the free segment a station name carries between the resource and
-- the load/unload marker: today it is "" or the storage icon, but it is meant to
-- generalise to arbitrary custom signals/text later. We return it already rendered
-- as a string so a consumer never has to interpret it.
--
-- wagon_quality matters for the NAME, not just the built stock: a consumer
-- rebuilding a matching station name must suffix the wagon tag with ",quality=<q>"
-- and ONLY when q ~= "normal" (see quality_suffix). Station matching is a
-- byte-for-byte compare, so a normal-quality shape must keep producing the bare,
-- pre-quality tag.

-- The group segment for a state's auto-name. v1: derived from the storage flag
-- (which has no mechanical role in this mod - name only). This is the single seam
-- to widen when custom group segments land.
-- A fluid temperature sits in front of it, as in the station name: the
-- consumer's "[good]..group..marker" then rebuilds the very same string.
local function group_segment(state, temp)
  return TEMP.tag(temp) .. (state.storage and "[virtual-signal=stc2-storage]" or "")
end

-- Append one shape to `out`, deduped by signature. `wagons` is the wagon count of
-- that shape (varies per resource on a typed-multi main, constant otherwise).
-- `cat_id` is set for a category station: its rendered "[marker][icon]" segment
-- REPLACES the resource in the name, so a consumer must use it instead of picking
-- a good; its name and sprite are there for display.
local function push_shape(out, seen, state, wagons, cat_id, temp)
  if not state.wagon_type then return end          -- no chosen rolling-stock -> no shape
  if not (wagons and wagons > 0) then return end
  local category = cat_id and CAT.tag(cat_id) or nil
  if category or state.kind ~= KIND.FLUID then temp = nil end
  local group = category and "" or group_segment(state, temp)
  local sig = table.concat({ state.kind, state.wagon_type, state.wagon_quality or "normal",
                             wagons, group, category or "" }, "\0")
  if seen[sig] then return end
  seen[sig] = true
  local c = category and CAT.get(cat_id)
  out[#out + 1] = {
    kind          = state.kind,
    wagon_type    = state.wagon_type,
    wagon_quality = state.wagon_quality or "normal",
    wagons        = wagons,
    group         = group,          -- already-rendered station-name segment; do not interpret
    storage       = (not category) and not not state.storage,  -- kept for a readable interrupt label on the consumer side
    category      = category,       -- nil, or the segment that replaces the resource
    temperature   = temp,           -- nil, or the fluid temperature already rendered in `group`
    category_name   = c and c.name or nil,
    category_sprite = c and CAT.sprite(cat_id) or nil,
  }
end

-- Collect every distinct shape a single main contributes into `out`.
--   single       -> 1 shape, #probes wagons
--   multi shared -> 1 shape, #probes wagons (all goods share the generic probes)
--   multi typed  -> 1 shape PER resource, #typed-probes-of-that-resource wagons
--
-- READ-ONLY: we must not drive stations or write outputs here (this runs when
-- another mod queries us, not on our tick). So we call discover() for the wire
-- topology and, for a typed-multi, evaluate_typed() (pure reads) - never
-- refresh(), which renames stops and writes signals.
local function collect_models(state, out, seen)
  if not (state.entity and state.entity.valid) then return end
  discover(state)  -- refresh probes/typed_probes/stops from the live wire network
  local has_gen   = #(state.probes or {}) > 0
  local has_typed = #(state.typed_probes or {}) > 0
  if is_multi(state) and has_typed and not has_gen then
    -- purely-typed multi: one shape per typed resource (each has its own wagon
    -- count). A multi wired with BOTH generic and typed probes is the "mix" error
    -- state (refresh() requests 0 trains and doesn't drive the stop), so we expose
    -- no shape for it either - matching the runtime rather than inventing shapes.
    local em = evaluate_typed(state)  -- pure: reads buffers/prototypes, mutates nothing
    for _, info in ipairs(em.per_good or {}) do
      push_shape(out, seen, state, #(info.rows or {}), info.category, info.temperature)
    end
  elseif not (is_multi(state) and has_typed) then
    -- single, or shared-buffer multi: all wagons are the generic probes.
    -- (A mix multi falls through to nothing.)
    local cat = (not is_multi(state)) and BUF.category(state)
    local n = #(state.probes or {})
    if is_multi(state) then
      -- one shape per temperature among the goods (none -> the plain shape)
      local any = false
      for _, g in ipairs(state.goods or {}) do
        any = true
        push_shape(out, seen, state, n, nil, g.temperature)
      end
      if not any then push_shape(out, seen, state, n, nil, nil) end
    else
      push_shape(out, seen, state, n, cat or nil, BUF.temperature(state))
    end
  end
end


return {
  PRIORITY_LEVELS = PRIORITY_LEVELS,
  apply_config = apply_config,
  build_station_name = build_station_name,
  clear_overlay = clear_overlay,
  collect_models = collect_models,
  config_of = config_of,
  default_state = default_state,
  ensure_power = ensure_power,
  ensure_storage = ensure_storage,
  level_index = level_index,
  migrate_all = migrate_all,
  migrate_state = migrate_state,
  quality_suffix = quality_suffix,
  read_tracked_signal = read_tracked_signal,
  refresh = refresh,
  station_category = BUF.category,
  station_temperature = BUF.temperature,
  release_stops = BUF.release_split,
  update_overlay = update_overlay,
  wagon_filter = wagon_filter,
  walk_network = walk_network,
}
