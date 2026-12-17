-- Smart Train Combinator - runtime
--
-- MODEL
--   * 1 PROBE shell = 1 WAGON. Place X probes -> trains here are X wagons long.
--     Probe INPUT side -> that wagon's dedicated buffer chests/tanks.
--     Probe OUTPUT side -> the MAIN ("leash", discovery only).
--   * The MAIN is the only brain. Each refresh:
--       1. walk the leash -> enumerate probes + the train stop;
--       2. read EACH probe's input network in isolation (wagons never sum);
--       3. per wagon: loads = floor(buffer / per_wagon_capacity)   (loading)
--                     loads = floor(free   / per_wagon_capacity)   (unloading)
--       4. trains = MIN(loads over wagons) clamped to [min,max] (your limit).
--   * Output: train count on the configured signal (default signal-L); the stop
--     is driven (train limit / enable).

--
-- Code layout: scripts/constants.lua, scripts/core.lua (no GUI), scripts/gui.lua;
-- this file only registers events, the remote interface and the commands.

local C = require("scripts.constants")
local CLOSE = C.CLOSE
local CONFIG = C.CONFIG
local CONTENT = C.CONTENT
local DIRECTION = C.DIRECTION
local DIR_SW = C.DIR_SW
local FLUIDBTN = C.FLUIDBTN
local GATE_CHK = C.GATE_CHK
local GATE_CONST = C.GATE_CONST
local GATE_OP = C.GATE_OP
local GATE_OPS = C.GATE_OPS
local GATE_SIG = C.GATE_SIG
local GATE_SIG2 = C.GATE_SIG2
local GOODS_FRAME = C.GOODS_FRAME
local GOODS_TABLE = C.GOODS_TABLE
local GOOD_BTN = C.GOOD_BTN
local ITEMBTN = C.ITEMBTN
local KIND = C.KIND
local LINK_LIM = C.LINK_LIM
local LINK_NM = C.LINK_NM
local LINK_PRIO = C.LINK_PRIO
local LINK_WC = C.LINK_WC
local M = C.M
local MAIN = C.MAIN
local MAXF = C.MAXF
local TEMP = C.TEMP
local MAX_GOODS = C.MAX_GOODS
local MONITOR = C.MONITOR
local MON_CLOSE = C.MON_CLOSE
local MON_TOGGLE = C.MON_TOGGLE
local MULTI = C.MULTI
local NETCFG = C.NETCFG
local NET_CLOSE = C.NET_CLOSE
local NET_TOGGLE = C.NET_TOGGLE
local OUTPUT = C.OUTPUT
local OVERVIEW = C.OVERVIEW
local OV_CLOSE = C.OV_CLOSE
local OV_DIRS = C.OV_DIRS
local OV_EYE = C.OV_EYE
local OV_F_DIR = C.OV_F_DIR
local OV_F_RES = C.OV_F_RES
local OV_F_STORE = C.OV_F_STORE
local OV_F_TYPE = C.OV_F_TYPE
local OV_STORES = C.OV_STORES
local OV_TYPES = C.OV_TYPES
local OV_WAGON = C.OV_WAGON
local POWER = C.POWER
local PRIO_DD = C.PRIO_DD
local PROBE = C.PROBE
local SIGP = C.SIGP
local STOPCFG = C.STOPCFG
local STOP_CLOSE = C.STOP_CLOSE
local STOP_TOGGLE = C.STOP_TOGGLE
local STORAGE_CHK = C.STORAGE_CHK
local TYPED = C.TYPED
local TYPEDWIN = C.TYPEDWIN
local TYPED_CLOSE = C.TYPED_CLOSE
local TYPED_ELEM = C.TYPED_ELEM
local TYPED_FLUID = C.TYPED_FLUID
local TYPE_SW = C.TYPE_SW
local WAGON = C.WAGON
local WINDOW = C.WINDOW
local is_multi = C.is_multi

local core = require("scripts.core")
local PRIORITY_LEVELS = core.PRIORITY_LEVELS
local apply_config = core.apply_config
local clear_overlay = core.clear_overlay
local collect_models = core.collect_models
local config_of = core.config_of
local default_state = core.default_state
local ensure_power = core.ensure_power
local ensure_storage = core.ensure_storage
local migrate_all = core.migrate_all
local migrate_state = core.migrate_state
local read_tracked_signal = core.read_tracked_signal
local refresh = core.refresh
local update_overlay = core.update_overlay
local wagon_filter = core.wagon_filter

local gui = require("scripts.gui")
local build_base_gui = gui.build_base_gui
local build_monitor_gui = gui.build_monitor_gui
local build_net_gui = gui.build_net_gui
local build_overview_gui = gui.build_overview_gui
local build_stop_gui = gui.build_stop_gui
local build_typed_gui = gui.build_typed_gui
local close_gui = gui.close_gui
local close_overview = gui.close_overview
local destroy_win = gui.destroy_win
local gui_state = gui.gui_state
local mon_unit_pref = gui.mon_unit_pref
local ov_filters = gui.ov_filters
local ov_populate = gui.ov_populate
local refresh_and_update = gui.refresh_and_update
local reposition_secondaries = gui.reposition_secondaries
local toggle_overview = gui.toggle_overview
local update_monitor = gui.update_monitor
local update_net = gui.update_net
local update_open = gui.update_open
local update_stop = gui.update_stop

local CAT = require("scripts.categories")
local CATG = gui.CATG
local GHOST = gui.GHOST
local close_typed = gui.close_typed
local CATUI = C.CATUI

local typed_out, typed_in = CAT.typed_out, CAT.typed_in

remote.add_interface("smart-train-combinator", {
  -- Distinct train shapes described by every main on `surface_index`.
  -- Returns a list of { kind, wagon_type, wagon_quality, wagons, group, storage,
  -- category, category_name, category_sprite }. A shape with `category` is a
  -- category station: that segment replaces the resource in the station name.
  get_models = function(surface_index)
    ensure_storage()  -- a freshly-loaded save may not have ticked yet
    local out, seen = {}, {}
    for _, state in pairs(storage.mains) do
      if state.entity and state.entity.valid
         and state.entity.surface.index == surface_index then
        collect_models(state, out, seen)
      end
    end
    -- Stable, readable order for consumers' pickers: kind (item first), then wagon
    -- count, then storage, then wagon type. storage.mains iteration order is not
    -- meaningful on its own.
    table.sort(out, function(a, b)
      if a.kind ~= b.kind then return a.kind < b.kind end            -- "fluid" < "item"
      if a.wagons ~= b.wagons then return a.wagons < b.wagons end
      if a.storage ~= b.storage then return b.storage end            -- non-storage first
      if (a.category or "") ~= (b.category or "") then              -- plain shapes first
        return (a.category or "") < (b.category or "")
      end
      if a.wagon_type ~= b.wagon_type then return a.wagon_type < b.wagon_type end
      return (a.wagon_quality or "") < (b.wagon_quality or "")
    end)
    return out
  end,
})

-- ===========================================================================
-- GUI
-- ===========================================================================

script.on_event(defines.events.on_gui_opened, function(event)
  ensure_storage()
  local player = game.get_player(event.player_index)
  if not player then return end
  local e = event.entity
  if not (e and e.valid) then return end
  -- Ghosts are "entity-ghost", the real name is in ghost_name. Their config
  -- rides in their tags (read back by on_built), which the windows edit.
  if e.name == "entity-ghost" then
    local gn = e.ghost_name
    if gn == MAIN or gn == MULTI then
      GHOST.open_main(player, e)
    elseif gn == TYPED then
      GHOST.open_typed(player, e)
    elseif gn == PROBE then
      player.opened = nil
    end
    return
  end
  if e.name == PROBE then
    -- passive shell: suppress its vanilla arithmetic GUI
    player.opened = nil
    return
  end
  if e.name == TYPED then
    storage.typed_guis[player.index] = e.unit_number
    build_typed_gui(player, e)
    return
  end
  if e.name ~= MAIN and e.name ~= MULTI then return end
  local state = storage.mains[e.unit_number]
  if not state then return end
  migrate_state(state)
  state.topo_nets = nil  -- the player is looking: show the live wiring, not the cache
  storage.guis[player.index] = e.unit_number
  build_base_gui(player, state)
  -- Secondary windows are opt-in and remembered per player (default: closed).
  if storage.stopcfg_pref[player.index] then build_stop_gui(player, state, true) end
  if storage.monitor_pref[player.index] then build_monitor_gui(player, state, true) end
  if storage.netcfg_pref[player.index]  then build_net_gui(player, state, true) end
  refresh_and_update(player, state)
end)

script.on_event(defines.events.on_gui_closed, function(event)
  -- Ignore spurious closes (e.g. a choose-elem-button opening its picker swaps
  -- player.opened and fires on_gui_closed with a non-custom gui_type).
  if event.gui_type ~= defines.gui_type.custom then return end
  if not (event.element and event.element.valid) then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  if event.element.name == WINDOW then
    close_gui(player)
  elseif event.element.name == TYPEDWIN then
    close_typed(player)
  elseif event.element.name == OVERVIEW then
    close_overview(player)
  end
end)

-- Open / toggle the overview from the shortcut-bar button or the custom key.
script.on_event(defines.events.on_lua_shortcut, function(event)
  if event.prototype_name ~= "stc2-open-overview" then return end
  local player = game.get_player(event.player_index)
  if player then toggle_overview(player) end
end)
script.on_event("stc2-open-overview", function(event)
  local player = game.get_player(event.player_index)
  if player then toggle_overview(player) end
end)

-- Remember where the player drags the secondary windows, so they reopen in place
-- instead of jumping back to a default spot.
-- When the base window is dragged, the glued secondary windows follow it.
script.on_event(defines.events.on_gui_location_changed, function(event)
  local el = event.element
  if not (el and el.valid and el.name == WINDOW) then return end
  local player = game.get_player(event.player_index)
  if player then reposition_secondaries(player) end
end)

script.on_event(defines.events.on_gui_click, function(event)
  local name = event.element.name
  -- Overview: close button, or a per-row "eye" (focus module + open its GUI).
  if name == OV_CLOSE then
    local player = game.get_player(event.player_index)
    if player then close_overview(player) end
    return
  elseif name:sub(1, #OV_EYE) == OV_EYE then
    local player = game.get_player(event.player_index)
    local un = tonumber(name:sub(#OV_EYE + 1))
    local state = un and storage.mains[un]
    if player and state and state.entity and state.entity.valid then
      close_overview(player)
      player.centered_on = state.entity   -- focus the module (handles other surfaces)
      player.opened = state.entity         -- open its GUI via on_gui_opened
    end
    return
  end
  if name:sub(1, 9) == "stc2-cat-" then
    local player = game.get_player(event.player_index)
    if not player then return end
    if name == CATUI.CLOSE then
      CATG.close(player)
    elseif name == CATUI.SAVE then
      CATG.save(player)
    elseif name == CATUI.DEL then
      CATG.delete(player)
    elseif name == CATUI.TYPED_EDIT then
      CATG.edit_typed(player)
    elseif name == CATUI.EDIT then
      local state = gui_state(event)
      if state then CATG.edit_module(player, state) end
    end
    return
  end
  if name == CLOSE then
    local player = game.get_player(event.player_index)
    if player then player.opened = nil end -- triggers on_gui_closed
  elseif name == TYPED_CLOSE then
    local player = game.get_player(event.player_index)
    if player then player.opened = nil end -- triggers on_gui_closed (TYPEDWIN)
  elseif name == STOP_TOGGLE then
    local player = game.get_player(event.player_index)
    local state  = gui_state(event)
    if player and state then
      if player.gui.screen[STOPCFG] then
        destroy_win(player, STOPCFG)
        storage.stopcfg_pref[player.index] = false
      else
        build_stop_gui(player, state)
        storage.stopcfg_pref[player.index] = true
        update_stop(player, state)
      end
    end
  elseif name == STOP_CLOSE then
    local player = game.get_player(event.player_index)
    if player then
      destroy_win(player, STOPCFG)
      storage.stopcfg_pref[player.index] = false
    end
  elseif name == MON_TOGGLE then
    local player = game.get_player(event.player_index)
    local state  = gui_state(event)
    if player and state then
      if player.gui.screen[MONITOR] then
        destroy_win(player, MONITOR)
        storage.monitor_pref[player.index] = false
      else
        build_monitor_gui(player, state)
        storage.monitor_pref[player.index] = true
        update_monitor(player, state)
      end
    end
  elseif name == MON_CLOSE then
    local player = game.get_player(event.player_index)
    if player then
      destroy_win(player, MONITOR)
      storage.monitor_pref[player.index] = false
    end
  elseif name == M.UNIT then
    -- Read-only preference: it changes how the monitor prints, not what it computes.
    -- Pressed = stacks, released = raw units.
    local player = game.get_player(event.player_index)
    local state  = gui_state(event)
    if player and state then
      local stacks = mon_unit_pref(player) == "stacks"
      storage.mon_unit[player.index] = stacks and "units" or "stacks"
      update_monitor(player, state)
    end
  elseif name == M.H_FOLD then
    local player = game.get_player(event.player_index)
    local state  = gui_state(event)
    if player and state then
      storage.hist_fold[player.index] = (not storage.hist_fold[player.index]) or nil
      update_monitor(player, state)
    end
  elseif name:sub(1, #M.FOLD) == M.FOLD then
    local player = game.get_player(event.player_index)
    local state  = gui_state(event)
    local idx    = tonumber(name:sub(#M.FOLD + 1))
    if player and state and idx then
      local fold = storage.mon_fold[player.index] or {}
      fold[idx] = (not fold[idx]) or nil
      storage.mon_fold[player.index] = fold
      update_monitor(player, state)
    end
  elseif name == NET_TOGGLE then
    local player = game.get_player(event.player_index)
    local state  = gui_state(event)
    if player and state then
      if player.gui.screen[NETCFG] then
        destroy_win(player, NETCFG)
        storage.netcfg_pref[player.index] = false
      else
        build_net_gui(player, state)
        storage.netcfg_pref[player.index] = true
        update_net(player, state)
      end
    end
  elseif name == NET_CLOSE then
    local player = game.get_player(event.player_index)
    if player then
      destroy_win(player, NETCFG)
      storage.netcfg_pref[player.index] = false
    end
  end
end)

script.on_event(defines.events.on_gui_selection_state_changed, function(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  if event.element.name == CATUI.TYPED_DD then
    CATG.select_typed(player, event.element)
    return
  end
  if event.element.name == CATUI.OV_FILTER then
    local dd = event.element
    local ids = (dd.tags and dd.tags.ids) or {}
    ov_filters(player.index).category = ids[dd.selected_index - 1]
    storage.overview_sig[player.index] = nil  -- filter changed -> force a full rebuild
    ov_populate(player)
    return
  end
  local state  = gui_state(event)
  if not (player and state) then return end
  if event.element.name == CATUI.DD then
    CATG.select_module(player, state, event.element)
    return
  elseif event.element.name == PRIO_DD then
    state.priority_level = PRIORITY_LEVELS[event.element.selected_index] or "medium"
  elseif event.element.name == GATE_OP then
    state.gate_op = GATE_OPS[event.element.selected_index] or "<"
  else
    return
  end
  refresh_and_update(player, state)
end)

-- Multi module: rebuild the goods list from the whole grid (compact, keep the
-- order), each fluid with the temperature typed under its slot. A fluid already
-- listed is skipped: the shared probes read one signal per fluid, which cannot
-- tell two temperatures apart (typed probes can). Changing the goods themselves
-- invalidates the dispatch indices, so it is reset; a temperature alone is not.
local function read_goods_grid(player, state)
  local win = player.gui.screen[WINDOW]
  local gt  = win and win["stc2-body"][CONTENT][GOODS_FRAME]
  gt = gt and gt[GOODS_TABLE]
  if not gt then return end
  local is_fluid = (state.kind == KIND.FLUID)
  local goods, seen = {}, {}
  for i = 1, MAX_GOODS do
    local el = gt[GOOD_BTN .. i]
    local v = el and el.elem_value
    if v then
      if is_fluid then
        local fname = (type(v) == "table" and v.name or v)
        local tf = gt[TEMP.GOOD .. i]
        if not seen[fname] then
          seen[fname] = true
          goods[#goods + 1] = { name = fname, quality = "normal",
                                temperature = tf and TEMP.parse(tf.text) or nil }
        end
      else
        goods[#goods + 1] = { name = v.name, quality = v.quality or "normal" }
      end
    end
  end
  local old, same = state.goods or {}, true
  if #old ~= #goods then same = false end
  for i = 1, #goods do
    local o, g = old[i], goods[i]
    if not (o and o.name == g.name and (o.quality or "normal") == g.quality) then same = false end
  end
  state.goods = goods
  if not same then
    state.request_queue = {}
    state.active_request = nil
    state.released_train_id = nil
  end
end

script.on_event(defines.events.on_gui_elem_changed, function(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  -- Overview: resource filter picker (item when Type=Solid, fluid when Type=Liquid).
  -- Empty value = all resources of that type.
  if event.element.name == OV_F_RES then
    local v = event.element.elem_value
    local f = ov_filters(player.index)
    f.resource = v and (type(v) == "table" and v.name or v) or nil
    storage.overview_sig[player.index] = nil  -- filter changed -> force a full rebuild
    ov_populate(player)
    local win = player.gui.screen[OVERVIEW]
    if win and win.valid then player.opened = win end  -- restore ESC-to-close
    return
  end
  -- Overview: inline wagon picker on a module row (the only editable control).
  if event.element.name:sub(1, #OV_WAGON) == OV_WAGON then
    local un = tonumber(event.element.name:sub(#OV_WAGON + 1))
    local state = un and storage.mains[un]
    if state then
      local v = event.element.elem_value
      state.wagon_type    = v and v.name or nil
      state.wagon_quality = v and v.quality or "normal"
      refresh(state)
      -- Picking in the choose-elem-button stole player.opened from the overview;
      -- restore it so ESC still closes the overview.
      local win = player.gui.screen[OVERVIEW]
      if win and win.valid then player.opened = win end
      -- If this module's GUI is open for some player, keep it in sync.
      for pi, gun in pairs(storage.guis) do
        if gun == un then
          local p = game.get_player(pi)
          if p and p.valid then update_open(p, state) end
        end
      end
    end
    return
  end
  if event.element.name == CATUI.ICON then
    CATG.icon_changed(player)
    return
  end
  -- typed-probe resource picker (its own window, no main state). Item OR fluid,
  -- mutually exclusive: picking one clears the other, and the category pin.
  if event.element.name == TYPED_ELEM or event.element.name == TYPED_FLUID then
    local un = storage.typed_guis[player.index]
    if un then
      local win = player.gui.screen[TYPEDWIN]
      local row = win and win["stc2-typed-body"]["stc2-typed-content"]["stc2-typed-row"]
      local v = event.element.elem_value
      if event.element.name == TYPED_ELEM then
        storage.typed[un] = v and { name = v.name, quality = v.quality or "normal", fluid = false } or {}
        if row and row[TYPED_FLUID] then row[TYPED_FLUID].elem_value = nil end
      else
        local tf = row and row[TEMP.TYPED]
        storage.typed[un] = v and { name = (type(v) == "table" and v.name or v), quality = "normal", fluid = true,
                                    temperature = tf and TEMP.parse(tf.text) or nil } or {}
        if row and row[TYPED_ELEM] then row[TYPED_ELEM].elem_value = nil end
      end
      local cat_row = win and win["stc2-typed-body"]["stc2-typed-content"]["stc2-typed-cat-row"]
      if v and cat_row then
        cat_row[CATUI.TYPED_DD].selected_index = 1
        cat_row[CATUI.TYPED_EDIT].enabled = false
      end
      GHOST.save_typed(un)
    end
    return
  end
  local state = gui_state(event)
  if not state then return end
  local name = event.element.name
  if name == ITEMBTN then
    local v = event.element.elem_value  -- { name, quality } or nil
    state.icon         = v and v.name or nil
    state.icon_quality = (v and v.quality) or "normal"
    refresh_and_update(player, state)
  elseif name == FLUIDBTN then
    local v = event.element.elem_value  -- fluid name string (or table) or nil
    state.icon         = v and (type(v) == "table" and v.name or v) or nil
    state.icon_quality = "normal"
    refresh_and_update(player, state)
  elseif name == WAGON then
    local v = event.element.elem_value
    state.wagon_type    = v and v.name or nil
    state.wagon_quality = v and v.quality or "normal"
    refresh_and_update(player, state)
  elseif name == OUTPUT then
    local v = event.element.elem_value
    if v then
      -- Normalize: a logistic-section slot needs a trivial (quality-pinned) filter
      -- to carry a non-zero count, otherwise set_slot rejects it.
      state.output_signal = { type = v.type or "item", name = v.name, quality = v.quality or "normal" }
      refresh_and_update(player, state)
    end
  elseif name == SIGP then
    local v = event.element.elem_value
    if v then
      state.priority_output_signal = { type = v.type or "item", name = v.name, quality = v.quality or "normal" }
      refresh_and_update(player, state)
    end
  elseif name == GATE_SIG then
    local v = event.element.elem_value
    state.gate_signal = v and { type = v.type or "item", name = v.name, quality = v.quality or "normal" } or nil
    refresh_and_update(player, state)
  elseif name == GATE_SIG2 then
    local v = event.element.elem_value
    state.gate_signal2 = v and { type = v.type or "item", name = v.name, quality = v.quality or "normal" } or nil
    refresh_and_update(player, state)
  elseif name:sub(1, #GOOD_BTN) == GOOD_BTN then
    read_goods_grid(player, state)
    refresh_and_update(player, state)
  end
end)

script.on_event(defines.events.on_gui_switch_state_changed, function(event)
  local player = game.get_player(event.player_index)
  local state  = gui_state(event)
  if not (player and state) then return end
  if event.element.name == DIR_SW then
    state.direction = (event.element.switch_state == "right") and DIRECTION.UNLOAD or DIRECTION.LOAD
    refresh_and_update(player, state)
    return
  end
  if event.element.name == CATUI.MODE_SW then
    CATG.set_mode(player, state, event.element.switch_state == "right")
    return
  end
  if event.element.name ~= TYPE_SW then return end
  do
    local new_kind = (event.element.switch_state == "right") and KIND.FLUID or KIND.ITEM
    if new_kind ~= state.kind then
      local is_fluid = (new_kind == KIND.FLUID)
      state.kind = new_kind
      state.icon = nil  -- an item is not a fluid; clear the previous good
      state.icon_quality = "normal"
      state.category = nil  -- a category holds one Type too
      CATG.close(player)
      -- drop a now-incompatible wagon
      if state.wagon_type then
        local proto = prototypes.entity[state.wagon_type]
        local want  = is_fluid and "fluid-wagon" or "cargo-wagon"
        if not proto or proto.type ~= want then state.wagon_type = nil end
      end
      if is_multi(state) then
        -- the goods block changes shape (item grid <-> single fluid): rebuild.
        state.goods = {}
        state.request_queue = {}
        state.active_request = nil
        state.released_train_id = nil
        build_base_gui(player, state)
        refresh_and_update(player, state)
        return
      end
      -- single-good: swap chooser + retarget wagon picker in place
      local good_flow = player.gui.screen[WINDOW]["stc2-body"][CONTENT][CONFIG]["stc2-good-flow"]
      good_flow[ITEMBTN].visible  = not is_fluid
      good_flow[FLUIDBTN].visible = is_fluid
      good_flow[ITEMBTN].elem_value  = nil
      good_flow[FLUIDBTN].elem_value = nil
      local wagon_btn = player.gui.screen[WINDOW]["stc2-body"][CONTENT][CONFIG][WAGON]
      wagon_btn.elem_filters = wagon_filter(new_kind)
      if not state.wagon_type then wagon_btn.elem_value = nil end
      CATG.fill(player.gui.screen[WINDOW]["stc2-body"][CONTENT][CONFIG]["stc2-cat-flow"][CATUI.DD],
                state.entity.force.index, new_kind, nil)
    end
    refresh_and_update(player, state)
  end
end)

script.on_event(defines.events.on_gui_text_changed, function(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  local ename = event.element.name
  if ename == TEMP.TYPED then
    -- typed-probe window: only a pinned fluid carries a temperature
    local r = storage.typed[storage.typed_guis[player.index] or 0]
    if r and r.fluid and r.name then r.temperature = TEMP.parse(event.element.text) end
    GHOST.save_typed(storage.typed_guis[player.index])
    return
  end
  local state  = gui_state(event)
  if not state then return end
  if ename == TEMP.MAIN then
    state.temperature = TEMP.parse(event.element.text)
  elseif ename:sub(1, #TEMP.GOOD) == TEMP.GOOD then
    if state.typed_mode then return end  -- typed temperatures live on the probes
    read_goods_grid(player, state)
  elseif event.element.name == MAXF then
    local n = tonumber(event.element.text)
    if n then state.max_trains = math.max(0, math.floor(n)) end
  elseif event.element.name == GATE_CONST then
    local n = tonumber(event.element.text)
    state.gate_constant = n and math.floor(n) or 0
  else
    return
  end
  refresh_and_update(player, state)
end)

-- Overview filter radio groups: name is "<group>-<option>". Selecting one clears
-- the group's siblings, updates the filter, and repopulates the list.
local OV_RADIO_GROUPS = {
  [OV_F_TYPE]  = { options = OV_TYPES,  key = "type" },
  [OV_F_DIR]   = { options = OV_DIRS,   key = "direction" },
  [OV_F_STORE] = { options = OV_STORES, key = "storage" },
}

script.on_event(defines.events.on_gui_checked_state_changed, function(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  -- Overview filter radios first (no main state involved).
  local nm = event.element.name
  for group, def in pairs(OV_RADIO_GROUPS) do
    if nm:sub(1, #group + 1) == group .. "-" then
      local chosen = nm:sub(#group + 2)
      local win = player.gui.screen[OVERVIEW]
      local col = win and win["stc2-ov-body"]["stc2-ov-cols"]["stc2-ov-left"]["stc2-ov-left-flow"]
      local flow = col and col[group]
      if flow then
        for _, opt in ipairs(def.options) do
          local rb = flow[group .. "-" .. opt]
          if rb then rb.state = (opt == chosen) end
        end
      end
      local f = ov_filters(player.index)
      f[def.key] = chosen
      storage.overview_sig[player.index] = nil  -- filter changed -> force a full rebuild
      if group == OV_F_TYPE then
        -- The resource picker's kind depends on Type (and the item/fluid switch is
        -- only shown for Type=all); rebuild the whole window to reshape the left column.
        f.resource, f.category = nil, nil
        build_overview_gui(player)
      else
        ov_populate(player)
      end
      return
    end
  end
  local state = gui_state(event)
  if not (player and state) then return end
  if event.element.name == LINK_LIM then
    state.link_train_count = event.element.state
  elseif event.element.name == LINK_NM then
    state.train_stop_name = event.element.state
  elseif event.element.name == LINK_WC then
    state.name_wagon_count = event.element.state
  elseif event.element.name == LINK_PRIO then
    state.link_priority = event.element.state
  elseif event.element.name == STORAGE_CHK then
    state.storage = event.element.state
  elseif event.element.name == GATE_CHK then
    state.gate_enabled = event.element.state  -- update_net re-greys the condition row
  else
    return
  end
  refresh_and_update(player, state)
end)

-- ===========================================================================
-- Tick: each main is refreshed once per refresh interval (map setting, in
-- seconds), in its own slot of the storage.period-tick cycle, so the work is
-- spread evenly over every tick instead of landing in a few heavy ones (a
-- frame-time spike shows as stutter even at a low average).
-- A main whose GUI is open is also refreshed every SUBTICK ticks (4/s) for
-- responsiveness.
-- ===========================================================================
local PASS    = 60  -- ticks per second
local SUBTICK = 15
script.on_event(defines.events.on_tick, function(event)
  ensure_storage()
  if not storage.period then
    local seconds = settings.global["stc2-refresh-interval"].value
    storage.period = PASS * seconds
    -- Deep passes stay ~10 s apart whatever the interval.
    storage.deep_every = math.max(1, math.ceil(10 / seconds))
  end
  local tick  = event.tick
  local slot  = tick % storage.period
  local slots = storage.slots

  for un in pairs(storage.unslotted) do
    local state = storage.mains[un]
    if state then
      -- Mains sharing a slot get different deep-pass phases, so a tick never
      -- carries more than one deep refresh.
      state.slot = storage.next_slot
      state.deep_in = storage.deep_phase + 1
      storage.next_slot = (storage.next_slot + 1) % storage.period
      if storage.next_slot == 0 then storage.deep_phase = (storage.deep_phase + 1) % storage.deep_every end
      slots[state.slot] = slots[state.slot] or {}
      slots[state.slot][un] = true
    end
    storage.unslotted[un] = nil
  end

  local due = slots[slot]
  if due then
    for un in pairs(due) do
      local state = storage.mains[un]
      if not (state and state.slot == slot) then
        due[un] = nil
      elseif not (state.entity and state.entity.valid) then
        due[un] = nil
        core.release_stops(state, nil)
        storage.mains[un] = nil
      else
        -- Every deep_every-th pass, a deep refresh: rewalk the wires and rewrite the
        -- outputs even if unchanged, so a change the caches cannot see still
        -- heals. Each main counts down on its own, from the phase it was given
        -- with its slot, so the deep passes never line up.
        local left = (state.deep_in or 1) - 1
        if left <= 0 then
          state.out_sig, state.tracked_sig, state.topo_nets = nil, nil, nil
          left = storage.deep_every
        end
        state.deep_in = left
        refresh(state)
      end
    end
  end

  if tick % SUBTICK ~= 0 then return end

  local refreshed = {}
  for _, un in pairs(storage.guis) do
    local state = storage.mains[un]
    if state and state.slot ~= slot and not refreshed[un] then
      refreshed[un] = true
      refresh(state)
    end
  end

  for player_index, un in pairs(storage.guis) do
    local player = game.get_player(player_index)
    local state  = GHOST.main(un)
    if not (player and player.valid and state) then
      storage.guis[player_index] = nil
    elseif state.ghost and not state.entity.valid then
      close_gui(player)  -- the ghost was built or removed
    else
      if not state.ghost then update_open(player, state) end
      reposition_secondaries(player)  -- keep glued (self-correcting, fixes first-open placement)
    end
  end

  for player_index, un in pairs(storage.typed_guis) do
    local probe = GHOST.probe(un)
    if not (probe and probe.valid) then
      local player = game.get_player(player_index)
      if player then close_typed(player) else storage.typed_guis[player_index] = nil end
    end
  end

  -- Refresh the overview list for anyone who has it open (fill bars + call dot
  -- evolve). state.eval / trains_call are kept fresh by the mains loop above.
  for player_index in pairs(storage.overview_guis) do
    local player = game.get_player(player_index)
    if player and player.valid and player.gui.screen[OVERVIEW] then
      ov_populate(player)
    else
      storage.overview_guis[player_index] = nil
    end
  end
end)

-- A new interval changes the cycle length: hand every main a fresh slot.
script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
  if event.setting ~= "stc2-refresh-interval" then return end
  storage.period, storage.slots = nil, nil
  storage.next_slot, storage.deep_phase = 0, 0
  ensure_storage()
end)

-- ===========================================================================
-- Entity lifecycle
-- ===========================================================================
local function on_built(event)
  ensure_storage()
  local e = event.entity or event.created_entity
  if not (e and e.valid) then return end
  GHOST.revived(e.unit_number)
  if e.name == MAIN or e.name == MULTI then
    local st = default_state(e)
    if event.tags and event.tags.stc2 then apply_config(st, event.tags.stc2) end
    if e.name == MAIN then
      read_tracked_signal(st)  -- a parametrized blueprint substitutes the resource here
    end
    storage.mains[e.unit_number] = st
    storage.unslotted[e.unit_number] = true
    ensure_power(st)
    update_overlay(st)  -- show the arrow (and resource, if a blueprint set one) at once
  elseif e.name == TYPED then
    storage.typed[e.unit_number] = typed_in(event.tags and event.tags.stc2_typed, e.force.index)
  end
end

local function on_removed(event)
  ensure_storage()
  local e = event.entity
  if e and e.valid then
    if e.name == MAIN or e.name == MULTI then
      local st = storage.mains[e.unit_number]
      local tap = (st and st.power and st.power.valid) and st.power
        or e.surface.find_entities_filtered({ name = POWER, position = e.position, radius = 0.5 })[1]
      if tap then tap.destroy() end
      if st then clear_overlay(st); core.release_stops(st, nil) end
      storage.mains[e.unit_number] = nil
    elseif e.name == TYPED then
      storage.typed[e.unit_number] = nil
    end
  end
end

local filters = { { filter = "name", name = MAIN }, { filter = "name", name = MULTI }, { filter = "name", name = PROBE }, { filter = "name", name = TYPED } }
script.on_event(defines.events.on_built_entity,                on_built, filters)
script.on_event(defines.events.on_robot_built_entity,          on_built, filters)
script.on_event(defines.events.on_space_platform_built_entity, on_built, filters)
script.on_event(defines.events.script_raised_built,            on_built)
script.on_event(defines.events.script_raised_revive,           on_built)

script.on_event(defines.events.on_player_mined_entity, on_removed)
script.on_event(defines.events.on_robot_mined_entity,  on_removed)
script.on_event(defines.events.on_space_platform_mined_entity, on_removed)
script.on_event(defines.events.on_entity_died,         on_removed)
script.on_event(defines.events.script_raised_destroy,  on_removed)

script.on_init(ensure_storage)
script.on_configuration_changed(migrate_all)

-- A deleted player's GUI preferences would otherwise sit in the save forever.
-- Only on_player_removed ("behaves like the player never existed"), NEVER
-- on_player_left_game: a player who merely disconnects must find their windows and
-- their stacks/units choice as they left them. storage.typed is keyed by probe
-- unit_number, not by player, so it is deliberately absent from this list.
script.on_event(defines.events.on_player_removed, function(event)
  ensure_storage()
  local pi = event.player_index
  for _, t in pairs({
    storage.guis, storage.monitor_pref, storage.mon_unit, storage.mon_fold,
    storage.hist_fold, storage.stopcfg_pref, storage.netcfg_pref,
    storage.typed_guis, storage.overview_guis, storage.overview_filters,
    storage.overview_sig, storage.cat_edit,
  }) do
    t[pi] = nil
  end
end)

-- ===========================================================================
-- Blueprint: write each main's config into its blueprint entity tags so it can
-- be restored on build (read back in on_built via event.tags).
-- ===========================================================================
local function event_blueprint(event)
  -- 2.x hands the blueprint to the event: `stack` for an item in the inventory or
  -- cursor, `record` for one in the library ("select new contents" on a library
  -- blueprint). Without the record, a reassigned library blueprint lost its tags.
  if event.stack and event.stack.valid_for_read and event.stack.is_blueprint then return event.stack end
  if event.record and event.record.valid then return event.record end
  local player = game.get_player(event.player_index)
  if not player then return nil end
  local bp = player.blueprint_to_setup
  if bp and bp.valid_for_read then return bp end
  local cs = player.cursor_stack
  if cs and cs.valid_for_read and cs.is_blueprint then return cs end
  return nil
end

script.on_event(defines.events.on_player_setup_blueprint, function(event)
  local bp = event_blueprint(event)
  if not bp then return end
  local count = bp.get_blueprint_entity_count()
  if not count or count == 0 then return end
  local mapping = event.mapping and event.mapping.valid and event.mapping.get() or nil
  if not mapping then return end
  ensure_storage()
  for i = 1, count do
    local source = mapping[i]
    if source and source.valid then
      local name = source.name
      if name == MAIN or name == MULTI then
        local st = storage.mains[source.unit_number]
        if st then bp.set_blueprint_entity_tag(i, "stc2", config_of(st)) end
      elseif name == TYPED then
        local out = typed_out(storage.typed[source.unit_number])
        if out then bp.set_blueprint_entity_tag(i, "stc2_typed", out) end
      elseif name == "entity-ghost" then
        -- a not-yet-built module keeps the config it was planned with
        local gn, tags = source.ghost_name, source.tags
        if tags and (gn == MAIN or gn == MULTI) and tags.stc2 then
          bp.set_blueprint_entity_tag(i, "stc2", tags.stc2)
        elseif tags and gn == TYPED and tags.stc2_typed then
          bp.set_blueprint_entity_tag(i, "stc2_typed", tags.stc2_typed)
        end
      end
    end
  end
end)

-- Copy-paste of entity settings (shift-RClick / shift-LClick) between two mains.
-- Either side may be a ghost, whose config is its tags.
local function proto_name(e) return e.name == "entity-ghost" and e.ghost_name or e.name end
script.on_event(defines.events.on_entity_settings_pasted, function(event)
  local src, dst = event.source, event.destination
  if not (src and dst and src.valid and dst.valid) then return end
  -- only paste between two combinators of the SAME kind
  local kind = proto_name(src)
  if (kind ~= MAIN and kind ~= MULTI) or proto_name(dst) ~= kind then return end
  ensure_storage()
  local cfg
  if src.name == "entity-ghost" then
    cfg = src.tags and src.tags.stc2
  else
    local ss = storage.mains[src.unit_number]
    cfg = ss and config_of(ss)
  end
  if dst.name == "entity-ghost" then
    if cfg then
      local tags = dst.tags or {}
      tags.stc2 = cfg
      dst.tags = tags
    end
    return
  end
  local ds = storage.mains[dst.unit_number]
  -- The paste has just overwritten the destination's output slots.
  if ds then ds.out_sig, ds.tracked_sig = nil, nil end
  if cfg and ds then
    apply_config(ds, cfg)
    ds.request_queue, ds.active_request, ds.released_train_id = {}, nil, nil
    refresh(ds)
  end
end)

-- Cloning (editor clone, space platform, etc.) carries config to the new main.
script.on_event(defines.events.on_entity_cloned, function(event)
  local src, dst = event.source, event.destination
  if not (src and dst and src.valid and dst.valid) then return end
  ensure_storage()
  if dst.name == TYPED then
    storage.typed[dst.unit_number] = typed_in(typed_out(storage.typed[src.unit_number]), dst.force.index)
    return
  end
  if dst.name ~= MAIN and dst.name ~= MULTI then return end
  local st = default_state(dst)
  local ss = storage.mains[src.unit_number]
  if ss then apply_config(st, config_of(ss)) end
  storage.mains[dst.unit_number] = st
  storage.unslotted[dst.unit_number] = true
  ensure_power(st)  -- adopts an area-cloned tap if one landed here, else creates one
end)

-- ===========================================================================
-- /stc-debug : hover a main and run it to print everything the mod computes
-- (handy to spot-check fluid stations and the per-wagon numbers in-game).
-- Does not disable achievements (unlike the /c console).
-- ===========================================================================
commands.add_command("stc-debug", "Print Smart Train Combinator values for the hovered unit", function(cmd)
  local player = game.get_player(cmd.player_index)
  if not player then return end
  local e = player.selected
  if not (e and e.valid and e.name == MAIN) then
    player.print("[STC] Hover over a Smart Train Combinator (the main unit), then run /stc-debug.")
    return
  end
  ensure_storage()
  local st = storage.mains[e.unit_number]
  if not st then player.print("[STC] no state for this unit"); return end
  refresh(st)
  local ev = st.eval or {}
  player.print(("[STC] %s %s | good=%s q=%s wagon=%s(%s) | trains=%s prio=%s | stored=%s cap=%s | probes=%d stops=%d"):format(
    tostring(st.kind), tostring(st.direction), tostring(st.icon), tostring(st.icon_quality),
    tostring(st.wagon_type), tostring(st.wagon_quality),
    tostring(st.trains_call), tostring(st.current_priority),
    tostring(ev.stored_total), tostring(ev.cap_total), #(st.probes or {}), #(st.stops or {})))
  player.print(("[STC] per-wagon capacity = %s"):format(tostring(ev.cap)))
  for i, r in ipairs(ev.rows or {}) do
    player.print(("   wagon %d: stored=%d  cap=%d  loads=%d%s"):format(
      i, r.stored, r.capacity, r.loads, (i == ev.bottleneck_idx) and "   <- min" or ""))
  end
end)

-- Exercise the public get_models interface on the caller's surface (the exact
-- path Train Foundry uses), and print the distinct shapes it returns.
commands.add_command("stc-models", "List the distinct train shapes get_models exposes for this surface", function(cmd)
  local player = game.get_player(cmd.player_index)
  if not player then return end
  local models = remote.call("smart-train-combinator", "get_models", player.surface.index)
  player.print(("[STC] get_models -> %d shape(s) on %s"):format(#models, player.surface.name))
  for i, m in ipairs(models) do
    player.print(("  #%d  kind=%s wagon=%s(%s) x%d  group=%q  storage=%s"):format(
      i, m.kind, m.wagon_type, m.wagon_quality, m.wagons, m.group, tostring(m.storage)))
  end
end)
