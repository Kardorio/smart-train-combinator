-- Smart Train Combinator - module windows and the overview.

local flib_gui = require("__flib__.gui")

local C = require("scripts.constants")
local CAP_LBL = C.CAP_LBL
local CLOSE = C.CLOSE
local CONFIG = C.CONFIG
local CONTENT = C.CONTENT
local DIRECTION = C.DIRECTION
local DIR_SW = C.DIR_SW
local FLUIDBTN = C.FLUIDBTN
local GATE_CHK = C.GATE_CHK
local GATE_CONST = C.GATE_CONST
local GATE_OP = C.GATE_OP
local GATE_OP_CAPS = C.GATE_OP_CAPS
local GATE_SIG = C.GATE_SIG
local GOODS_FRAME = C.GOODS_FRAME
local GOODS_HINT = C.GOODS_HINT
local GOODS_TABLE = C.GOODS_TABLE
local GOOD_BTN = C.GOOD_BTN
local ITEMBTN = C.ITEMBTN
local KIND = C.KIND
local LEASH_CONNECTORS = C.LEASH_CONNECTORS
local LINK_LIM = C.LINK_LIM
local LINK_NM = C.LINK_NM
local LINK_PRIO = C.LINK_PRIO
local LINK_WC = C.LINK_WC
local M = C.M
local MAIN = C.MAIN
local MAXF = C.MAXF
local MAX_GOODS = C.MAX_GOODS
local MONITOR = C.MONITOR
local MON_CLOSE = C.MON_CLOSE
local MON_HINT = C.MON_HINT
local MON_TOGGLE = C.MON_TOGGLE
local MULTI = C.MULTI
local NAME_PREVIEW = C.NAME_PREVIEW
local NETCFG = C.NETCFG
local NET_CLOSE = C.NET_CLOSE
local NET_CONN = C.NET_CONN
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
local OV_LIST = C.OV_LIST
local OV_STORES = C.OV_STORES
local OV_TYPES = C.OV_TYPES
local OV_WAGON = C.OV_WAGON
local PRIO_DD = C.PRIO_DD
local PRIO_LBL = C.PRIO_LBL
local SIGP = C.SIGP
local STATUS = C.STATUS
local STOPCFG = C.STOPCFG
local STOP_CLOSE = C.STOP_CLOSE
local STOP_TOGGLE = C.STOP_TOGGLE
local STORAGE_CHK = C.STORAGE_CHK
local ST_ICON = C.ST_ICON
local ST_LABEL = C.ST_LABEL
local TRAINS = C.TRAINS
local TYPEDWIN = C.TYPEDWIN
local TYPED_CLOSE = C.TYPED_CLOSE
local TYPED_ELEM = C.TYPED_ELEM
local TYPED_FLUID = C.TYPED_FLUID
local TYPE_SW = C.TYPE_SW
local W = C.W
local WAGON = C.WAGON
local WINDOW = C.WINDOW
local gate_op_index = C.gate_op_index
local is_multi = C.is_multi

local core = require("scripts.core")
local build_station_name = core.build_station_name
local ensure_storage = core.ensure_storage
local level_index = core.level_index
local quality_suffix = core.quality_suffix
local refresh = core.refresh
local station_category = core.station_category
local station_temperature = core.station_temperature
local TEMP = C.TEMP
local wagon_filter = core.wagon_filter
local walk_network = core.walk_network

local CAT = require("scripts.categories")
local CATUI = C.CATUI

local function fmt(n) return tostring(math.floor(n)) end

-- The category tracked by a single module in category mode, or by a multi
-- module's active request.
local function tracked_category(state)
  return station_category(state)
end

local function good_caption(state)
  local cat = tracked_category(state)
  if cat then return (CAT.tag(cat) or "") .. " " end
  if not state.icon then return "" end
  return state.kind == KIND.FLUID
    and ("[fluid=" .. state.icon .. "]" .. TEMP.tag(station_temperature(state)) .. " ")
    or ("[item=" .. state.icon .. "] ")
end

-- Buffer fill as a percentage. This is the number the multi module's dispatch
-- decides on (it requests the emptiest buffer), so it is shown rather than left
-- implicit in the qty/total pair.
local function fmt_fill(stored, capacity)
  if not capacity or capacity <= 0 then return "—" end
  local pct = (stored or 0) / capacity * 100
  if pct < 0 then pct = 0 elseif pct > 100 then pct = 100 end
  -- a nearly-empty-but-not-empty buffer must not read as a flat 0%
  if pct > 0 and pct < 1 then return "<1 %" end
  return string.format("%d %%", math.floor(pct + 0.5))
end

-- "how long ago" for a history line, at the granularity that reads best: seconds
-- under a minute, minutes+seconds under an hour, then hours+minutes. Factorio runs
-- at 60 ticks/s.
local function fmt_ago(ticks)
  local s = math.floor(math.max(0, ticks) / 60)
  if s < 60 then return { "stc2-gui.ago-s", tostring(s) } end
  local m = math.floor(s / 60)
  -- Seconds stop earning their place past a few minutes: "12 min 47 s" reads no
  -- better than "12 min", so keep them only while the arrival is still recent.
  if m < 5 and s % 60 ~= 0 then return { "stc2-gui.ago-ms", tostring(m), tostring(s % 60) } end
  if m < 60 then return { "stc2-gui.ago-m", tostring(m) } end
  if m % 60 == 0 then return { "stc2-gui.ago-h", tostring(math.floor(m / 60)) } end
  return { "stc2-gui.ago-hm", tostring(math.floor(m / 60)), tostring(m % 60) }
end

-- Icon for the stacks/units toggle. The vanilla "stack size" pictograph reads best,
-- but a mod could remove the signal, so fall back to a core sprite rather than
-- leaving an unlabelled empty button.
local function unit_sprite()
  local s = "virtual-signal/signal-stack-size"
  if helpers and helpers.is_valid_sprite_path and not helpers.is_valid_sprite_path(s) then
    return "utility/side_menu_production_icon"
  end
  return s
end

-- The player's monitor unit preference (the toggle's own state).
local function mon_unit_pref(player)
  return storage.mon_unit[player.index] or "stacks"
end

-- Monitor amount unit actually applied. Stacks are the default for items; fluids
-- have no stacks so they stay raw whatever the drop-down says.
local function mon_unit(player, state)
  if state.kind == KIND.FLUID then return "units" end
  return mon_unit_pref(player)
end

-- Render an amount of `icon` in the player's chosen unit. In stack mode a value
-- is shown with one decimal below 10 stacks, so a part-filled wagon does not
-- collapse to a flat "0".
local function fmt_amount(amount, icon, unit)
  if unit ~= "stacks" then return fmt(amount) end
  local item = icon and prototypes.item[icon]
  local ss   = item and item.stack_size or 0
  if ss <= 0 then return fmt(amount) end
  local stacks = amount / ss
  if stacks > 0 and stacks < 10 then return string.format("%.1f", stacks) end
  return tostring(math.floor(stacks))
end

--- Refresh the live bits of the BASE window (status line + direction icon).
local function update_base(player, state)
  local window = player.gui.screen[WINDOW]
  if not (window and window.valid) then return end
  local content = window["stc2-body"][CONTENT]

  local icon_el  = content[STATUS][ST_ICON]
  local label_el = content[STATUS][ST_LABEL]
  local multi    = is_multi(state)

  -- A single module tracks a good or a category: only the chosen row is shown.
  local cat_mode = (not multi) and state.cat_mode or false
  local cfg = content[CONFIG]
  if not multi then
    cfg[CATUI.MODE_SW].switch_state = cat_mode and "right" or "left"
    cfg["stc2-good-lbl"].visible, cfg["stc2-good-flow"].visible = not cat_mode, not cat_mode
    cfg["stc2-cat-lbl"].visible, cfg["stc2-cat-flow"].visible = cat_mode, cat_mode
    cfg["stc2-cat-flow"][CATUI.EDIT].enabled = state.category ~= nil
    local temp_vis = (state.kind == KIND.FLUID) and not cat_mode
    local gf = cfg["stc2-good-flow"]
    gf[TEMP.LBL].visible, gf[TEMP.MAIN].visible = temp_vis, temp_vis
  end

  if state.ghost then return end

  -- error states take priority
  if state.error == "mix" then
    icon_el.sprite = "flib_indicator_red"; label_el.caption = { "stc2-gui.status-err-mix" }; return
  elseif state.error == "typed-on-single" then
    icon_el.sprite = "flib_indicator_red"; label_el.caption = { "stc2-gui.status-err-typed" }; return
  elseif state.error == "stop-conflict" then
    icon_el.sprite = "flib_indicator_red"; label_el.caption = { "stc2-gui.status-err-stop-conflict" }; return
  elseif state.error == "no-power" then
    icon_el.sprite = "flib_indicator_red"; label_el.caption = { "stc2-gui.status-err-no-power" }; return
  elseif state.error == "probe-no-power" then
    icon_el.sprite = "flib_indicator_red"; label_el.caption = { "stc2-gui.status-err-probe-power" }; return
  end

  local typed = multi and state.typed_mode
  if multi then
    local gf = content[GOODS_FRAME]
    local gt = gf and gf[GOODS_TABLE]
    if gf and gf[GOODS_HINT] then gf[GOODS_HINT].visible = typed and true or false end
    local is_fluid = (state.kind == KIND.FLUID)
    local n = MAX_GOODS
    if gt and typed then
      -- show the detected resources (read-only) and grey the slots
      local pg = (state.eval_multi or {}).per_good or {}
      for i = 1, n do
        local b = gt[GOOD_BTN .. i]
        if b then
          b.enabled = false
          local g = pg[i]
          if is_fluid then
            b.elem_value = (g and g.icon and prototypes.fluid[g.icon]) and g.icon or nil
            local tf = gt[TEMP.GOOD .. i]
            if tf then
              tf.enabled = false
              tf.text = (g and g.temperature) and tostring(g.temperature) or ""
            end
          else
            b.elem_value = (g and g.icon and prototypes.item[g.icon]) and { name = g.icon, quality = g.quality or "normal" } or nil
          end
        end
      end
      state.grid_forced = true
    elseif gt then
      for i = 1, n do
        if gt[GOOD_BTN .. i] then gt[GOOD_BTN .. i].enabled = true end
        if gt[TEMP.GOOD .. i] then gt[TEMP.GOOD .. i].enabled = true end
      end
      -- after leaving typed mode, restore the player's own goods into the grid
      if state.grid_forced then
        for i = 1, n do
          local b, g = gt[GOOD_BTN .. i], state.goods[i]
          if b then
            if is_fluid then
              b.elem_value = (g and g.name and prototypes.fluid[g.name]) and g.name or nil
              local tf = gt[TEMP.GOOD .. i]
              if tf then tf.text = (g and g.temperature) and tostring(g.temperature) or "" end
            else
              b.elem_value = (g and g.name and prototypes.item[g.name]) and { name = g.name, quality = g.quality or "normal" } or nil
            end
          end
        end
        state.grid_forced = false
      end
    end
  end

  local nprobes  = typed and #(state.typed_probes or {}) or #(state.probes or {})
  local has_good
  if typed then        has_good = nprobes > 0
  elseif multi then    has_good = #(state.goods or {}) > 0
  elseif cat_mode then has_good = station_category(state) ~= nil
  else                 has_good = state.icon ~= nil end

  local ok = has_good and state.wagon_type ~= nil and nprobes > 0
  icon_el.sprite = ok and "flib_indicator_green" or "flib_indicator_red"
  if not has_good then
    label_el.caption = (typed and { "stc2-gui.status-typed-need" })
      or (cat_mode and { "stc2-gui.status-pick-category" }) or { "stc2-gui.status-pick-good" }
  elseif not state.wagon_type then
    label_el.caption = { "stc2-gui.status-pick-wagon" }
  elseif nprobes == 0 then
    label_el.caption = { "stc2-gui.status-need-probes" }
  elseif #(state.stops or {}) == 0 then
    label_el.caption = { "stc2-gui.status-working-nostop" }
  else
    label_el.caption = typed and { "stc2-gui.status-working-typed" } or { "stc2-gui.status-working" }
  end
end

--- Refresh the STOP window's live name preview. No-op if it's closed.
local function update_stop(player, state)
  local win = player.gui.screen[STOPCFG]
  if not (win and win.valid) then return end
  local nf = win["stc2-stop-body"]["stc2-stop-flow"]["stc2-name-frame"]["stc2-name-flow"]
  nf[LINK_WC].enabled = not not state.train_stop_name  -- grey out unless auto-naming is on
  -- A category station is never a storage one.
  if nf[STORAGE_CHK] then
    nf[STORAGE_CHK].enabled = (not not state.train_stop_name) and not (state.cat_mode or station_category(state))
  end
  nf[NAME_PREVIEW].visible = not not state.train_stop_name  -- hide preview when auto-naming is off
  if not state.train_stop_name then return end
  if is_multi(state) then
    -- the multi name is dynamic (one good at a time); preview the first evaluated
    -- good as a sample (works for both shared and typed-probe modes).
    local pg = (state.eval_multi or {}).per_good or {}
    if pg[1] and (pg[1].icon or pg[1].category) then
      local si, sq, sc, st = state.icon, state.icon_quality, state.active_category, state.active_temperature
      state.icon, state.icon_quality, state.active_category, state.active_temperature
        = pg[1].icon, pg[1].quality, pg[1].category, pg[1].temperature
      local name = build_station_name(state)
      state.icon, state.icon_quality, state.active_category, state.active_temperature = si, sq, sc, st
      nf[NAME_PREVIEW].caption = name and { "stc2-gui.name-preview-multi", name }
                                       or { "stc2-gui.name-preview-unset" }
    else
      nf[NAME_PREVIEW].caption = { "stc2-gui.name-preview-unset" }
    end
    return
  end
  local name = build_station_name(state)
  if name then
    nf[NAME_PREVIEW].caption = { "stc2-gui.name-preview", name }
  else
    nf[NAME_PREVIEW].caption = { "stc2-gui.name-preview-unset" }
  end
end

-- Flatten either evaluator's output into ONE shape the monitor table renders:
-- a list of resources, each carrying its own per-probe rows. The single module
-- has exactly one resource (its tracked good); the multi module has one per
-- tracked/typed good. Amounts stay raw here - the unit is applied at render.
local function monitor_resources(state)
  -- The FIRST row holding the minimum is the bottleneck. Only that one gets the
  -- ←min marker: with several bays tied at the minimum, marking them all would
  -- read as "everything is the bottleneck" and point nowhere.
  local function first_min(rows, min_loads)
    for i, row in ipairs(rows) do if row.loads == min_loads then return i end end
  end
  if is_multi(state) then
    local em = state.eval_multi or { per_good = {} }
    local out = {}
    for gi, info in ipairs(em.per_good) do
      local rows = info.rows or {}
      out[gi] = {
        icon = info.icon, quality = info.quality, temperature = info.temperature, cap = info.cap, rows = rows,
        category = info.category, slots = info.slots,
        stored_total = info.stored_total or 0, cap_total = info.cap_total or 0,
        ready = info.ready_loads or 0, index = gi,
        bottleneck_idx = first_min(rows, info.ready_loads or 0),
      }
    end
    return out
  end
  local eval = state.eval or { rows = {}, cap = nil, raw = 0 }
  local cat = tracked_category(state)
  if not (state.icon or cat) then return {} end
  return { {
    icon = (not cat) and state.icon or nil, quality = state.icon_quality,
    temperature = station_temperature(state), category = cat, slots = eval.slots, cap = eval.cap, rows = eval.rows or {},
    stored_total = eval.stored_total or 0, cap_total = eval.cap_total or 0,
    ready = eval.raw or 0, index = 1, bottleneck_idx = eval.bottleneck_idx,
  } }
end

-- The two "storage" numbers for a row, in the direction that matters: loading
-- watches what has PILED UP, unloading watches the ROOM LEFT.
local function storage_pair(state, stored, capacity)
  if state.direction == DIRECTION.LOAD then return stored, capacity end
  return math.max(0, capacity - stored), capacity
end

-- Redraw the arrival-history block. Ages are relative to now, so this repaints on
-- every tick pass; the rows themselves only change when a train lands.
local function update_history(player, state, content)
  local head     = content[M.H_HEAD]
  local list     = content[M.H_LIST]
  local hist     = state.history or {}
  -- `not not`: hist_fold is nil until the player expands the block, and Lua's `and`
  -- would propagate that nil straight into `visible`, which demands a boolean.
  local expanded = not not (storage.hist_fold[player.index] and #hist > 0)

  head[M.H_FOLD].sprite = expanded and "utility/collapse" or "utility/expand"
  head[M.H_FOLD].enabled = #hist > 0
  head[M.H_LBL].caption = { "stc2-gui.history-head", tostring(#hist) }

  list.visible = expanded
  list.clear()
  if not expanded then return end
  for _, h in ipairs(hist) do
    local ic
    if h.category then
      ic = CAT.tag(h.category) or ""
    elseif not h.icon then
      ic = ""  -- multi module idle at the time: a train arrived unrequested
    elseif h.fluid then
      ic = "[fluid=" .. h.icon .. "]" .. TEMP.tag(h.temperature)
    else
      ic = "[item=" .. h.icon .. quality_suffix(h.quality) .. "]"
    end
    local ago = fmt_ago(game.tick - (h.tick or 0))
    local el = list.add({ type = "label", caption = { "stc2-gui.history-row", ic, ago } })
    el.style.font_color = { 0.75, 0.75, 0.75 }
  end
end

--- Refresh the MONITOR window (per-resource buffer readout). No-op if it's closed.
local function update_monitor(player, state)
  local mon = player.gui.screen[MONITOR]
  if not (mon and mon.valid) then return end
  local content = mon["stc2-mon-body"]["stc2-mon-content"]
  local unit    = mon_unit(player, state)
  local multi   = is_multi(state)
  local fluid   = (state.kind == KIND.FLUID)

  -- keep the unit drop-down honest when the Type switches under an open monitor
  local bar = mon.children[1]
  if bar and bar[M.UNIT] then
    bar[M.UNIT].visible = not fluid
    bar[M.UNIT].toggled = mon_unit_pref(player) == "stacks"
  end

  -- Header line: the multi module has no single tracked good, so it reports the
  -- active request instead of a per-wagon capacity.
  if multi then
    local em = state.eval_multi or { per_good = {} }
    local active = state.active_request
    if active and em.per_good[active] then
      content[CAP_LBL].caption = { "stc2-gui.multi-active", good_caption(state) }
    else
      content[CAP_LBL].caption = { "stc2-gui.multi-idle" }
    end
  elseif (state.eval or {}).cap then
    if state.eval.slots then
      content[CAP_LBL].caption = { "stc2-gui.cap-per-wagon-slots", fmt(state.eval.cap), good_caption(state) }
    else
      local icon = (fluid and not tracked_category(state)) and "" or good_caption(state)
      content[CAP_LBL].caption = { "stc2-gui.cap-per-wagon", fmt(state.eval.cap), icon }
    end
  else
    content[CAP_LBL].caption = { "stc2-gui.cap-per-wagon-unset" }
  end

  local qpos = {}
  if multi then for p, gi in ipairs(state.request_queue or {}) do qpos[gi] = p end end

  local res  = monitor_resources(state)
  local fold = storage.mon_fold[player.index] or {}
  local tbl  = content[M.TABLE]
  tbl.clear()

  -- One header row of 6. The ruled table separates the columns on its own, so the
  -- old storage/train group row is gone: it needed a colspan Factorio's table does
  -- not have, and left "storage" sitting over a single sub-column as if it labelled
  -- only that one. The group is carried by the column names instead (buffer qty vs
  -- wagon capacity), and in full by the tooltips.
  local function head(caption, tip)
    local el = tbl.add({ type = "label", caption = caption, style = "bold_label" })
    el.style.font_color = { 0.78, 0.76, 0.72 }
    if tip then el.tooltip = tip end
  end
  head({ "stc2-gui.col-item" })
  local loading = state.direction == DIRECTION.LOAD
  head(loading and { "stc2-gui.col-qty" } or { "stc2-gui.col-free" },
       loading and { "stc2-gui.tip-col-qty" } or { "stc2-gui.tip-col-free" })
  head({ "stc2-gui.col-total" }, { "stc2-gui.tip-col-total" })
  head({ "stc2-gui.col-fill" }, multi and { "stc2-gui.tip-col-fill-multi" } or { "stc2-gui.tip-col-fill" })
  head({ "stc2-gui.col-capacity" }, { "stc2-gui.tip-col-capacity" })
  head({ "stc2-gui.col-ready" }, { "stc2-gui.tip-col-ready" })

  -- No resource tracked yet: hide the whole table rather than rule an empty grid,
  -- and say so in the hint below it. (A tracked resource with no probe still gets
  -- its row, all zeros.)
  tbl.visible = #res > 0

  for _, r in ipairs(res) do
    local nprobes  = #r.rows
    local expanded = not not (fold[r.index] and nprobes > 1)
    local active   = multi and (state.active_request == r.index)

    -- resource cell: expander (only when there is per-probe detail to show) + icon
    local cell = tbl.add({ type = "flow", direction = "horizontal" })
    cell.style.vertical_align = "center"
    cell.style.horizontal_spacing = 2
    if nprobes > 1 then
      cell.add({
        type = "sprite-button", name = M.FOLD .. r.index,
        style = "frame_action_button", sprite = expanded and "utility/collapse" or "utility/expand",
        tooltip = { "stc2-gui.tip-fold" },
      }).style.size = 16
    else
      cell.add({ type = "empty-widget" }).style.width = 16
    end
    -- fluids have no quality; items must carry it or two qualities look identical.
    -- A category row counts slots (items), shown raw since it has no stack size.
    local ic
    if r.category then
      ic = CAT.tag(r.category) or ""
    else
      ic = fluid and ("[fluid=" .. (r.icon or "") .. "]" .. TEMP.tag(r.temperature))
                 or  ("[item=" .. (r.icon or "") .. quality_suffix(r.quality) .. "]")
    end
    cell.add({ type = "label", caption = ic,
                tooltip = r.slots and { "stc2-gui.cat-slots-tip" } or nil })

    local qty, total = storage_pair(state, r.stored_total, r.cap_total)
    local ready_cap  = fmt_amount(r.cap or 0, r.icon, unit)

    -- The multi module's row status (in progress / queued / ready) replaces the
    -- bare wagon count: the FIFO position is what you actually need there.
    local ready_txt
    if multi then
      if active               then ready_txt = { "stc2-gui.multi-row-active" }
      elseif qpos[r.index]    then ready_txt = { "stc2-gui.multi-row-queued", tostring(qpos[r.index]) }
      elseif r.ready >= 1     then ready_txt = { "stc2-gui.ready-n", tostring(r.ready) }
      else                         ready_txt = { "stc2-gui.multi-row-idle" } end
    else
      ready_txt = tostring(r.ready)
    end

    local function val(caption)
      local el = tbl.add({ type = "label", caption = caption })
      if active then el.style.font_color = { 1, 0.78, 0 } end
      return el
    end
    val(fmt_amount(qty, r.icon, unit))
    val(fmt_amount(total, r.icon, unit))
    val(fmt_fill(r.stored_total, r.cap_total))
    val(ready_cap)
    val(ready_txt)

    if expanded then
      for i, row in ipairs(r.rows) do
        local rq, rt = storage_pair(state, row.stored, row.capacity)
        local is_min = (i == r.bottleneck_idx)
        local pc = tbl.add({ type = "flow", direction = "horizontal" })
        pc.style.left_padding = 18
        pc.style.vertical_align = "center"
        pc.add({ type = "label", caption = { "stc2-gui.probe-row", tostring(i) } }).style.font_color =
          is_min and { 1, 0.78, 0 } or { 0.75, 0.75, 0.75 }
        local function pval(caption)
          local el = tbl.add({ type = "label", caption = caption })
          el.style.font_color = is_min and { 1, 0.78, 0 } or { 0.75, 0.75, 0.75 }
        end
        pval(fmt_amount(rq, r.icon, unit))
        pval(fmt_amount(rt, r.icon, unit))
        pval(fmt_fill(row.stored, row.capacity))
        pval("")  -- wagon capacity belongs to the resource, not the bay: shown once above
        pval(is_min and { "", tostring(row.loads), { "stc2-gui.min-suffix" } } or tostring(row.loads))
      end
    end
  end

  -- Why the table is empty or reads all-zeros: no resource tracked at all, or one
  -- tracked but no probe wired to read a buffer from.
  local any_probe = false
  for _, r in ipairs(res) do if #r.rows > 0 then any_probe = true break end end
  local msg
  if #res == 0 then
    msg = multi and { "stc2-gui.no-goods" } or { "stc2-gui.status-pick-good" }
  elseif not any_probe then
    msg = { "stc2-gui.no-probes" }
  end
  local hint = content[MON_HINT]
  hint.clear()
  hint.visible = msg ~= nil
  if msg then
    hint.add({ type = "label", caption = { "", "[color=180,180,180]", msg, "[/color]" } })
  end

  update_history(player, state, content)

  if multi then
    content[TRAINS].caption = { "stc2-gui.multi-l", tostring(state.trains_call or 0) }
    content[PRIO_LBL].visible = false
    return
  end

  content[TRAINS].caption = { "stc2-gui.trains-called", tostring(state.trains_call or 0), tostring(state.max_trains) }

  local prio_lbl = content[PRIO_LBL]
  if state.link_priority then
    local lvl_ls = { "stc2-gui.prio-" .. (state.priority_level or "medium") }
    local key = (state.direction == DIRECTION.LOAD) and "stc2-gui.priority-load" or "stc2-gui.priority-unload"
    prio_lbl.caption = { key, tostring(state.current_priority or 0), lvl_ls }
    prio_lbl.visible = true
  else
    prio_lbl.visible = false
  end
end

--- Refresh the NET ("Condition logique") window: connected count + gate row grey.
local function update_net(player, state)
  local win = player.gui.screen[NETCFG]
  if not (win and win.valid) then return end
  local content = win["stc2-net-body"]["stc2-net-content"]
  -- circuit network id(s) the main is wired to, coloured by wire (red / green)
  local parts = {}
  local rn = (not state.ghost) and state.entity.get_circuit_network(W.circuit_red)
  local gn = (not state.ghost) and state.entity.get_circuit_network(W.circuit_green)
  if rn then parts[#parts + 1] = "[color=255,90,90]" .. rn.network_id .. "[/color]" end
  if gn then parts[#parts + 1] = "[color=90,220,90]" .. gn.network_id .. "[/color]" end
  content[NET_CONN].caption = { "stc2-gui.net-connected", (#parts > 0) and table.concat(parts, "  ") or "—" }
  local row = content["stc2-gate-row"]
  local en = not not state.gate_enabled
  for _, nm in ipairs({ GATE_SIG, GATE_OP, GATE_CONST }) do
    if row[nm] then row[nm].enabled = en end
  end
end

--- Refresh whatever STC windows the player has open. (The stop-config window has
--- no live data, so it needs no update.)
local function update_open(player, state)
  update_base(player, state)
  update_stop(player, state)
  update_monitor(player, state)
  update_net(player, state)
end

-- Secondary windows have NO free position: they are glued to the base window
-- (stop-config on its left, monitor on its right) and follow it when it moves.
-- Called every update tick (self-correcting) and on each base drag. The offset
-- approximates a panel width; exact pixel widths aren't exposed by the API.
-- Approx widths (unscaled px): the stop panel (left) is narrower than the base
-- (right). With a short window title the base no longer balloons, so these clear
-- without overlap. Exact pixel widths aren't exposed by the API.
-- Fixed panel widths so the glued side panels sit flush (deterministic). The
-- multi module is wider to fit its 10 requested-resource slots on a single row.
-- Base window width. The single title ("Combinateur de gare intelligent" in FR)
-- plus the four titlebar action buttons overflowed the old 372, pushing the close
-- (X) button out of the frame; 416 gives the title room to breathe. The glued side
-- panels follow automatically: reposition_secondaries reads base_w for the right
-- column, and the left stop panel is offset by its own width (STOP_W), not base_w.
local BASE_W_MONO  = 416
local BASE_W_MULTI = 516
local STOP_W       = 372   -- stop panel width = left glue offset (independent of base_w)
local NET_H        = 182   -- "Condition logique" panel height (fixed content); monitor stacks below it
-- Monitor/net panel width. The monitor's buffer table carries 5 columns (item,
-- qty, total, capacity, ready) plus an indent for the folded probe rows, which no
-- longer fits the old 332. The net panel matches it so the glued stack stays flush.
local MON_W        = 420
local function reposition_secondaries(player)
  local base = player.gui.screen[WINDOW]
  if not (base and base.valid) then return end
  local un = storage.guis[player.index]
  local st = un and (storage.mains[un] or storage.ghost_mains[un])
  local base_w = (st and is_multi(st)) and BASE_W_MULTI or BASE_W_MONO
  local scale = player.display_scale or 1
  local bx, by = base.location.x, base.location.y
  local stop = player.gui.screen[STOPCFG]
  if stop and stop.valid then stop.location = { x = bx - math.floor(STOP_W * scale), y = by } end
  -- Right column: "Condition logique" on TOP (fixed height), monitor stacked
  -- BELOW it (or at the top if the condition panel is closed).
  local right_x = bx + math.floor(base_w * scale)
  local net = player.gui.screen[NETCFG]
  local net_open = net and net.valid
  if net_open then net.location = { x = right_x, y = by } end
  local mon = player.gui.screen[MONITOR]
  if mon and mon.valid then
    mon.location = { x = right_x, y = by + (net_open and math.floor(NET_H * scale) or 0) }
  end
end

local function destroy_win(player, name)
  local w = player.gui.screen[name]
  if w and w.valid then w.destroy() end
end

-- ===========================================================================
-- Ghosts: their config lives in their tags, which on_built reads when the ghost
-- is revived. A window opened on a ghost edits a detached state (state.ghost)
-- and writes it back to the tags after every change.
-- ===========================================================================
local GHOST = {}

function GHOST.main(un)
  return un and (storage.mains[un] or storage.ghost_mains[un]) or nil
end

function GHOST.probe(un)
  return un and (storage.ghost_typed[un] or game.get_entity_by_unit_number(un)) or nil
end

local function write_tag(ghost, key, value)
  if not (ghost and ghost.valid) then return end
  local tags = ghost.tags or {}
  tags[key] = value
  ghost.tags = tags
end

function GHOST.save(state)
  if state.ghost then write_tag(state.entity, "stc2", core.config_of(state)) end
end

function GHOST.save_typed(un)
  local ghost = storage.ghost_typed[un]
  if ghost then write_tag(ghost, "stc2_typed", CAT.typed_out(storage.typed[un])) end
end

-- Drop the detached states no window shows any more.
function GHOST.sweep()
  local open = {}
  for _, un in pairs(storage.guis) do open[un] = true end
  for un in pairs(storage.ghost_mains) do
    if not open[un] then storage.ghost_mains[un] = nil end
  end
  open = {}
  for _, un in pairs(storage.typed_guis) do open[un] = true end
  for un in pairs(storage.ghost_typed) do
    if not open[un] then storage.ghost_typed[un], storage.typed[un] = nil, nil end
  end
end

-- ===========================================================================
-- Custom categories: picker + editor window
-- ===========================================================================
local CATG = {}

-- Picker content: "(none)", the force's categories of this Type, "New…". The ids
-- ride in the element tags: a pick then maps to the category the list showed,
-- even if another player edited the list in between.
function CATG.fill(dd, force_index, kind, selected)
  local items, ids, index = { { "stc2-gui.cat-none" } }, {}, 1
  for _, c in ipairs(CAT.list(force_index, kind)) do
    local sprite = CAT.sprite(c.id)
    items[#items + 1] = (sprite and ("[img=" .. sprite .. "] ") or "") .. c.name
    ids[#ids + 1] = c.id
    if c.id == selected then index = #items end
  end
  items[#items + 1] = { "stc2-gui.cat-new" }
  dd.items = items
  dd.selected_index = index
  dd.tags = { ids = ids }
end

-- What a picker selection means: "none", "new", or a category id.
function CATG.pick(dd)
  local i, ids = dd.selected_index, (dd.tags and dd.tags.ids) or {}
  if i <= 1 then return "none" end
  if i > #ids + 1 then return "new" end
  return ids[i - 1]
end

function CATG.content(player)
  local win = player.gui.screen[CATUI.WIN]
  return win and win.valid and win["stc2-cat-body"]["stc2-cat-content"] or nil
end

CATG.MEMBER_COLS, CATG.MEMBER_ROWS = 10, 3

function CATG.members_table(player)
  local content = CATG.content(player)
  return content and content.children[4][CATUI.MEMBERS] or nil
end

function CATG.read_members(player)
  local out, grid = {}, CATG.members_table(player)
  for _, b in pairs(grid and grid.children or {}) do
    local v = b.elem_value
    if v then out[#out + 1] = (type(v) == "table") and v.name or v end
  end
  return out
end

function CATG.message(player, caption)
  local content = CATG.content(player)
  if content then content[CATUI.MSG].caption = caption or "" end
end

-- Editor window. `ctx` = { id (nil = new), kind, main = unit_number of the module
-- or probe = unit_number of the typed probe it was opened from }. Not made
-- player.opened: that would close the module window it sits next to.
function CATG.open(player, ctx)
  destroy_win(player, CATUI.WIN)
  storage.cat_edit[player.index] = ctx
  local c = ctx.id and CAT.get(ctx.id)
  flib_gui.add(player.gui.screen, {
    {
      type = "frame", name = CATUI.WIN, direction = "vertical",
      { type = "flow", style = "flib_titlebar_flow", drag_target = CATUI.WIN,
        { type = "label", style = "frame_title", ignored_by_interaction = true,
          caption = { c and "stc2-gui.cat-title-edit" or "stc2-gui.cat-title-new" } },
        { type = "empty-widget", style = "flib_titlebar_drag_handle", ignored_by_interaction = true },
        { type = "sprite-button", name = CATUI.CLOSE, style = "frame_action_button", sprite = "utility/close" },
      },
      { type = "frame", name = "stc2-cat-body", style = "inside_shallow_frame", direction = "vertical",
        style_mods = { padding = 12 },
        { type = "flow", name = "stc2-cat-content", direction = "vertical",
          style_mods = { vertical_spacing = 10, width = 320 },
          { type = "label", caption = { "stc2-gui.cat-help" },
            style_mods = { single_line = false, maximal_width = 320 } },
          { type = "table", column_count = 2, style_mods = { horizontal_spacing = 12, vertical_spacing = 8 },
            { type = "label", caption = { "stc2-gui.cat-name" } },
            { type = "textfield", name = CATUI.NAME, text = c and c.name or "" },
            { type = "label", caption = { "stc2-gui.cat-icon" } },
            { type = "choose-elem-button", name = CATUI.ICON, elem_type = "signal" },
            { type = "label", caption = { "stc2-gui.lbl-type" } },
            { type = "label", caption = { ctx.kind == KIND.FLUID and "stc2-gui.sw-liquid" or "stc2-gui.sw-solid" } },
          },
          { type = "label", caption = { "stc2-gui.cat-members" }, tooltip = { "stc2-gui.cat-members-tip" } },
          { type = "frame", style = "slot_button_deep_frame",
            { type = "table", name = CATUI.MEMBERS, column_count = CATG.MEMBER_COLS, style = "filter_slot_table" },
          },
          { type = "label", name = CATUI.MSG, caption = "",
            style_mods = { single_line = false, maximal_width = 320, font_color = { 1, 0.65, 0.3 } } },
          { type = "flow", direction = "horizontal",
            { type = "button", name = CATUI.DEL, style = "red_button", caption = { "stc2-gui.cat-delete" },
              visible = c ~= nil },
            { type = "empty-widget", style_mods = { horizontally_stretchable = true } },
            { type = "button", name = CATUI.SAVE, style = "confirm_button", caption = { "stc2-gui.cat-save" } },
          },
        },
      },
    },
  })
  local content = CATG.content(player)
  if c and CAT.sprite(c.id) then
    content.children[2][CATUI.ICON].elem_value = { type = c.icon.type, name = c.icon.name }
  end
  local members = c and CAT.members(c.id) or {}
  local grid = CATG.members_table(player)
  local elem = (ctx.kind == KIND.FLUID) and "fluid" or "item"
  for i = 1, CATG.MEMBER_COLS * CATG.MEMBER_ROWS do
    local b = grid.add({ type = "choose-elem-button", name = CATUI.MEMBER .. i, elem_type = elem,
                         style = "slot_button" })
    if members[i] then b.elem_value = members[i] end
  end
  player.gui.screen[CATUI.WIN].force_auto_center()
end

-- WINDOW 1 - Base config: what to track + how many trains. The default window
-- (player.opened). Its titlebar carries the toggles for the two other windows.
-- Two layouts: the classic single-good main, and the multi module (no single
-- good chooser, no Max field; a "requested resources" block sits at the bottom).
local function build_base_gui(player, state)
  destroy_win(player, WINDOW)
  local multi    = is_multi(state)
  local is_fluid = (state.kind == KIND.FLUID)

  -- Rows of the 2-column config table.
  local config_table = { type = "table", name = CONFIG, column_count = 2,
    style_mods = { horizontal_spacing = 16, vertical_spacing = 10, top_padding = 4 } }
  table.insert(config_table, { type = "label", caption = { "stc2-gui.lbl-type" } })
  table.insert(config_table, { type = "switch", name = TYPE_SW, switch_state = is_fluid and "right" or "left",
    left_label_caption = { "stc2-gui.sw-solid" }, right_label_caption = { "stc2-gui.sw-liquid" } })
  if not multi then
    table.insert(config_table, { type = "label", caption = { "stc2-gui.lbl-track" },
      tooltip = { "stc2-gui.cat-module-tip" } })
    table.insert(config_table, { type = "switch", name = CATUI.MODE_SW,
      switch_state = state.cat_mode and "right" or "left",
      left_label_caption = { "stc2-gui.sw-good" }, right_label_caption = { "stc2-gui.sw-category" } })
    table.insert(config_table, { type = "label", name = "stc2-good-lbl", caption = { "stc2-gui.lbl-good" } })
    -- a fluid's optional temperature sits on the same row, right of its picker
    table.insert(config_table, { type = "flow", name = "stc2-good-flow", direction = "horizontal",
      style_mods = { vertical_align = "center", horizontal_spacing = 8 },
      { type = "choose-elem-button", name = ITEMBTN,  elem_type = "item-with-quality" },
      { type = "choose-elem-button", name = FLUIDBTN, elem_type = "fluid" },
      { type = "label", name = TEMP.LBL, caption = { "stc2-gui.lbl-temperature" },
        tooltip = { "stc2-gui.temperature-tip" }, style_mods = { left_margin = 8 } },
      { type = "textfield", name = TEMP.MAIN, numeric = true,
        allow_decimal = false, allow_negative = true, tooltip = { "stc2-gui.temperature-tip" },
        text = state.temperature and tostring(state.temperature) or "", style_mods = { width = 60 } },
    })
    table.insert(config_table, { type = "label", name = "stc2-cat-lbl", caption = { "stc2-gui.lbl-category" } })
    table.insert(config_table, { type = "flow", name = "stc2-cat-flow", direction = "horizontal",
      style_mods = { vertical_align = "center" },
      { type = "drop-down", name = CATUI.DD, style_mods = { width = 200 } },
      { type = "sprite-button", name = CATUI.EDIT, style = "tool_button",
        sprite = "utility/rename_icon", tooltip = { "stc2-gui.cat-edit-tip" } },
    })
  end
  if not multi then
    -- the multi module is always unloading (it requests inbound resources), so it
    -- has no direction switch. The single module keeps Load/Unload + a Storage flag.
    table.insert(config_table, { type = "label", caption = { "stc2-gui.lbl-direction" } })
    table.insert(config_table, { type = "switch", name = DIR_SW, switch_state = (state.direction == DIRECTION.UNLOAD) and "right" or "left",
      left_label_caption = { "stc2-gui.sw-load" }, right_label_caption = { "stc2-gui.sw-unload" } })
  end
  table.insert(config_table, { type = "label", caption = { "stc2-gui.lbl-wagon" } })
  table.insert(config_table, { type = "choose-elem-button", name = WAGON, elem_type = "entity-with-quality",
    elem_filters = wagon_filter(state.kind) })
  if not multi then
    table.insert(config_table, { type = "label", caption = { "stc2-gui.lbl-max" } })
    table.insert(config_table, { type = "textfield", name = MAXF, numeric = true, allow_decimal = false, allow_negative = false,
      text = tostring(state.max_trains), style_mods = { width = 60 } })
  end

  -- Body content children (status indicator, preview, config table[, goods]).
  local content = { type = "flow", name = CONTENT, direction = "vertical",
    style_mods = { vertical_spacing = 10, minimal_width = 320, minimal_height = 400 } }
  table.insert(content, { type = "flow", name = STATUS, style = "flib_indicator_flow", visible = not state.ghost,
    { type = "sprite", name = ST_ICON, sprite = "flib_indicator_red", style_mods = { size = 16, stretch_image_to_widget_size = true } },
    { type = "label", name = ST_LABEL, caption = "" },
  })
  table.insert(content, { type = "entity-preview", name = "stc2-preview", style_mods = { minimal_height = 100, horizontally_stretchable = true } })
  table.insert(content, config_table)

  if multi then
    local n = MAX_GOODS
    local goods_table = { type = "table", name = GOODS_TABLE, column_count = MAX_GOODS,
      style_mods = { horizontal_spacing = 4, vertical_spacing = 4 } }
    for i = 1, n do
      table.insert(goods_table, { type = "choose-elem-button", name = GOOD_BTN .. i,
        elem_type = is_fluid and "fluid" or "item-with-quality" })
    end
    if is_fluid then
      -- second row: each fluid's optional temperature, under its slot
      for i = 1, n do
        local g = state.goods[i]
        table.insert(goods_table, { type = "textfield", name = TEMP.GOOD .. i, numeric = true,
          allow_decimal = false, allow_negative = true, tooltip = { "stc2-gui.temperature-tip" },
          text = (g and g.temperature) and tostring(g.temperature) or "",
          style_mods = { width = 40 } })
      end
    end
    table.insert(content, {
      type = "frame", name = GOODS_FRAME, style = "bordered_frame", direction = "vertical",
      style_mods = { horizontally_stretchable = true, top_padding = 6 },
      { type = "label", style = "caption_label", caption = { "stc2-gui.sec-goods" } },
      { type = "label", name = GOODS_HINT, caption = { "stc2-gui.goods-typed-hint" }, visible = false,
        style_mods = { single_line = false, maximal_width = 480, font_color = { 1, 0.85, 0.4 } } },
      goods_table,
    })
  end

  flib_gui.add(player.gui.screen, {
    {
      type = "frame", name = WINDOW, direction = "vertical",
      -- fixed width so glued side panels line up; the multi module is wider to fit
      -- its 10 requested-resource slots on a single row.
      style_mods = { width = multi and BASE_W_MULTI or BASE_W_MONO },
      tags = { main = state.entity.unit_number },
      { -- titlebar
        type = "flow", style = "flib_titlebar_flow", drag_target = WINDOW,
        { type = "label", style = "frame_title", caption = { multi and "stc2-gui.win-title-multi" or "stc2-gui.win-title" }, ignored_by_interaction = true },
        { type = "empty-widget", style = "flib_titlebar_drag_handle", ignored_by_interaction = true },
        { type = "sprite-button", name = STOP_TOGGLE, style = "frame_action_button",
          sprite = "item/train-stop", tooltip = { "stc2-gui.tip-stop" } },
        { type = "sprite-button", name = MON_TOGGLE, style = "frame_action_button",
          sprite = "stc2-monitor-icon", tooltip = { "stc2-gui.tip-monitor" }, visible = not state.ghost },
        { type = "sprite-button", name = NET_TOGGLE, style = "frame_action_button",
          sprite = "utility/circuit_network_panel", tooltip = { "stc2-gui.tip-net" } },
        { type = "sprite-button", name = CLOSE, style = "frame_action_button", sprite = "utility/close" },
      },
      { -- body
        type = "frame", name = "stc2-body", style = "inside_shallow_frame", direction = "vertical",
        style_mods = { padding = 12 },
        content,
      },
    },
  })

  local window   = player.gui.screen[WINDOW]
  local body_flow = window["stc2-body"][CONTENT]
  -- Guard against a good / wagon whose prototype no longer exists (mod removed
  -- or disabled): assigning an unknown name to elem_value raises a hard crash.
  if not multi then
    local good_flow = body_flow[CONFIG]["stc2-good-flow"]
    good_flow[ITEMBTN].visible  = not is_fluid
    good_flow[FLUIDBTN].visible = is_fluid
    local item_ok  = (not is_fluid) and state.icon and prototypes.item[state.icon] ~= nil
    local fluid_ok = is_fluid and state.icon and prototypes.fluid[state.icon] ~= nil
    good_flow[ITEMBTN].elem_value  = item_ok  and { name = state.icon, quality = state.icon_quality or "normal" } or nil
    good_flow[FLUIDBTN].elem_value = fluid_ok and state.icon or nil
    CATG.fill(body_flow[CONFIG]["stc2-cat-flow"][CATUI.DD], state.entity.force.index, state.kind, state.category)
  else
    local gt = body_flow[GOODS_FRAME][GOODS_TABLE]
    for i = 1, (MAX_GOODS) do
      local btn, g = gt[GOOD_BTN .. i], state.goods[i]
      if btn and g and g.name then
        if is_fluid and prototypes.fluid[g.name] then
          btn.elem_value = g.name
        elseif (not is_fluid) and prototypes.item[g.name] then
          btn.elem_value = { name = g.name, quality = g.quality or "normal" }
        end
      end
    end
  end
  local wagon_ok = state.wagon_type and prototypes.entity[state.wagon_type] ~= nil
  body_flow[CONFIG][WAGON].elem_value = wagon_ok and { name = state.wagon_type, quality = state.wagon_quality or "normal" } or nil
  body_flow["stc2-preview"].entity    = state.entity
  window.force_auto_center()
  player.opened = window
end

-- WINDOW 2 - Train-stop config: auto-naming, train-limit signal (L), priority
-- level + priority signal (P). Free-floating; parked left of the base window.
local function build_stop_gui(player, state, base_fresh)
  destroy_win(player, STOPCFG)

  flib_gui.add(player.gui.screen, {
    {
      type = "frame", name = STOPCFG, direction = "vertical",
      style_mods = { width = 372 },
      { -- titlebar (no drag_target: this panel is glued to the base, not free)
        type = "flow", style = "flib_titlebar_flow",
        { type = "label", style = "frame_title", caption = { "stc2-gui.stop-title" }, ignored_by_interaction = true },
        { type = "empty-widget", style = "flib_titlebar_drag_handle", ignored_by_interaction = true },
        { type = "sprite-button", name = STOP_CLOSE, style = "frame_action_button", sprite = "utility/close" },
      },
      {
        type = "frame", name = "stc2-stop-body", style = "inside_shallow_frame", direction = "vertical",
        style_mods = { padding = 12 },
        { type = "flow", name = "stc2-stop-flow", direction = "vertical",
          style_mods = { vertical_spacing = 12, minimal_width = 320, minimal_height = 400 },
          -- TOP section: automatic naming + live preview.
          { type = "frame", name = "stc2-name-frame", style = "bordered_frame", direction = "vertical",
            style_mods = { horizontally_stretchable = true },
            { type = "flow", name = "stc2-name-flow", direction = "vertical", style_mods = { vertical_spacing = 8 },
              { type = "label", style = "caption_label", caption = { "stc2-gui.sec-naming" } },
              { type = "checkbox", name = LINK_NM, state = not not state.train_stop_name,  caption = { "stc2-gui.chk-name" } },
              { type = "checkbox", name = LINK_WC, state = not not state.name_wagon_count, caption = { "stc2-gui.chk-wagon-count" },
                enabled = not not state.train_stop_name },
              { type = "checkbox", name = STORAGE_CHK, state = not not state.storage, caption = { "stc2-gui.chk-storage" },
                tooltip = { "stc2-gui.chk-storage-tip" }, enabled = not not state.train_stop_name },
              { type = "label", name = NAME_PREVIEW, caption = "" },
            },
          },
          -- BOTTOM section: how the stop is driven.
          { type = "frame", name = "stc2-drive-frame", style = "bordered_frame", direction = "vertical",
            style_mods = { horizontally_stretchable = true },
            { type = "flow", name = "stc2-drive-flow", direction = "vertical", style_mods = { vertical_spacing = 8 },
              { type = "label", style = "caption_label", caption = { "stc2-gui.sec-driving" } },
              { type = "checkbox", name = LINK_LIM, state = not not state.link_train_count, caption = { "stc2-gui.chk-limit" } },
              { type = "table", name = "stc2-limit-tbl", column_count = 2,
                style_mods = { horizontal_spacing = 12, vertical_spacing = 6, left_padding = 24 },
                { type = "label", caption = { "stc2-gui.lbl-output" } },
                { type = "choose-elem-button", name = OUTPUT, elem_type = "signal" },
              },
              { type = "line" },
              { type = "checkbox", name = LINK_PRIO, state = not not state.link_priority, caption = { "stc2-gui.chk-priority" } },
              { type = "table", name = "stc2-prio-tbl", column_count = 2,
                style_mods = { horizontal_spacing = 12, vertical_spacing = 6, left_padding = 24 },
                { type = "label", caption = { "stc2-gui.lbl-priority" } },
                { type = "drop-down", name = PRIO_DD,
                  items = { { "stc2-gui.prio-high" }, { "stc2-gui.prio-important" }, { "stc2-gui.prio-medium" }, { "stc2-gui.prio-low" } },
                  selected_index = level_index(state.priority_level) },
                { type = "label", caption = { "stc2-gui.lbl-prio-signal" } },
                { type = "choose-elem-button", name = SIGP, elem_type = "signal" },
              },
            },
          },
        },
      },
    },
  })

  local stopflow = player.gui.screen[STOPCFG]["stc2-stop-body"]["stc2-stop-flow"]
  local drive = stopflow["stc2-drive-frame"]["stc2-drive-flow"]
  drive["stc2-limit-tbl"][OUTPUT].elem_value = state.output_signal
  drive["stc2-prio-tbl"][SIGP].elem_value    = state.priority_output_signal
  -- multi module: auto-naming is mandatory -> lock the naming checkbox on
  if is_multi(state) then
    local nf = stopflow["stc2-name-frame"]["stc2-name-flow"]
    nf[LINK_NM].state   = true
    nf[LINK_NM].enabled = false
    nf[STORAGE_CHK].visible = false  -- storage marker is single-module only
  end
  reposition_secondaries(player)
end

-- WINDOW 3 - Monitor: the per-wagon buffer readout. Free-floating; parked right
-- of the base window. Toggled via the titlebar button.
local function build_monitor_gui(player, state, base_fresh)
  destroy_win(player, MONITOR)

  flib_gui.add(player.gui.screen, {
    {
      type = "frame", name = MONITOR, direction = "vertical",
      style_mods = { width = MON_W },
      { -- titlebar (no drag_target: glued to the base, not free)
        type = "flow", style = "flib_titlebar_flow",
        { type = "label", style = "frame_title", caption = { "stc2-gui.monitor-title" }, ignored_by_interaction = true },
        { type = "empty-widget", style = "flib_titlebar_drag_handle", ignored_by_interaction = true },
        -- Amount unit, as a toggle: pressed = stacks (the default), released = raw
        -- units. `frame_action_button` inverts the icon when toggled, so the pressed
        -- state reads without a second sprite. Items only - fluids have no stacks,
        -- so the button is hidden rather than lying about the unit.
        { type = "sprite-button", name = M.UNIT, style = "frame_action_button",
          sprite = unit_sprite(),
          toggled = mon_unit_pref(player) == "stacks",
          tooltip = { "stc2-gui.tip-unit" },
          visible = state.kind ~= KIND.FLUID },
        { type = "sprite-button", name = MON_CLOSE, style = "frame_action_button", sprite = "utility/close" },
      },
      {
        type = "frame", name = "stc2-mon-body", style = "inside_shallow_frame", direction = "vertical",
        style_mods = { padding = 12 },
        { type = "flow", name = "stc2-mon-content", direction = "vertical",
          style_mods = { vertical_spacing = 8, minimal_width = MON_W - 32, minimal_height = 218 },
          { type = "label", name = CAP_LBL, style = "caption_label", caption = "" },
          -- header: item | storage (qty/total) | train (capacity/ready), then one
          -- row per resource with its per-probe rows folded underneath.
          { type = "table", name = M.TABLE, column_count = 6, style = "stc2_grid_table" },
          { type = "flow", name = MON_HINT, direction = "vertical", visible = false },
          { type = "line" },
          { type = "label", name = TRAINS, caption = "" },
          { type = "label", name = PRIO_LBL, caption = "" },
          -- arrival history: collapsed by default (it is a diagnostic, not the
          -- headline), expanded state remembered per player.
          { type = "flow", name = M.H_HEAD, direction = "horizontal",
            style_mods = { vertical_align = "center", horizontal_spacing = 2 },
            { type = "sprite-button", name = M.H_FOLD, style = "frame_action_button",
              sprite = "utility/expand", tooltip = { "stc2-gui.tip-history" },
              style_mods = { size = 16 } },
            { type = "label", name = M.H_LBL, caption = "" },
          },
          { type = "flow", name = M.H_LIST, direction = "vertical",
            style_mods = { vertical_spacing = 2, left_padding = 18 }, visible = false },
        },
      },
    },
  })

  reposition_secondaries(player)
end

-- WINDOW 4 - "Condition logique": the circuit enable gate in its own panel
-- (vanilla style). Toggled by the network button; glued to the right of the
-- monitor (or the base). Applies to BOTH modules.
local function build_net_gui(player, state, base_fresh)
  destroy_win(player, NETCFG)

  flib_gui.add(player.gui.screen, {
    {
      type = "frame", name = NETCFG, direction = "vertical",
      style_mods = { width = MON_W },  -- same width as the monitor (they stack)
      { -- titlebar (no drag_target: glued to the base, not free)
        type = "flow", style = "flib_titlebar_flow",
        { type = "label", style = "frame_title", caption = { "stc2-gui.net-title" }, ignored_by_interaction = true },
        { type = "empty-widget", style = "flib_titlebar_drag_handle", ignored_by_interaction = true },
        { type = "sprite-button", name = NET_CLOSE, style = "frame_action_button", sprite = "utility/close" },
      },
      {
        type = "frame", name = "stc2-net-body", style = "inside_shallow_frame", direction = "vertical",
        style_mods = { padding = 12 },
        { type = "flow", name = "stc2-net-content", direction = "vertical",
          style_mods = { vertical_spacing = 10, minimal_width = 276 },
          { type = "label", name = NET_CONN, caption = "" },
          { type = "line" },
          { type = "checkbox", name = GATE_CHK, state = not not state.gate_enabled, caption = { "stc2-gui.chk-gate" } },
          -- left operand (signal slot) | comparator | right operand (constant).
          { type = "flow", name = "stc2-gate-row", direction = "horizontal",
            style_mods = { vertical_align = "center", horizontal_spacing = 6 },
            { type = "choose-elem-button", name = GATE_SIG, elem_type = "signal" },
            { type = "drop-down", name = GATE_OP, items = GATE_OP_CAPS, selected_index = gate_op_index(state.gate_op), style_mods = { minimal_width = 48 } },
            { type = "textfield", name = GATE_CONST, numeric = true, allow_decimal = false, allow_negative = true,
              text = tostring(state.gate_constant or 0), style_mods = { width = 70 } },
          },
        },
      },
    },
  })

  local content = player.gui.screen[NETCFG]["stc2-net-body"]["stc2-net-content"]
  local row = content["stc2-gate-row"]
  row[GATE_SIG].elem_value = state.gate_signal
  local en = not not state.gate_enabled
  for _, nm in ipairs({ GATE_SIG, GATE_OP, GATE_CONST }) do
    if row[nm] then row[nm].enabled = en end
  end
  reposition_secondaries(player)
end

-- The kind (item/fluid) of the MAIN this probe is wired to, so the typed probe
-- offers the matching picker (you can't pin the wrong kind). nil if not wired yet.
local function probe_main_kind(probe)
  for _, e in pairs(walk_network(probe, LEASH_CONNECTORS)) do
    if e.name == MAIN or e.name == MULTI then
      local st = storage.mains[e.unit_number]
      if st then return st.kind end
    elseif e.name == "entity-ghost" and (e.ghost_name == MAIN or e.ghost_name == MULTI) then
      local st = storage.ghost_mains[e.unit_number]
      local cfg = e.tags and e.tags.stc2
      return (st and st.kind) or (cfg and cfg.kind) or KIND.ITEM
    end
  end
end

-- Typed-probe window: pin ONE resource to this probe (item or fluid, matching
-- the wired main's Type). Its own little window (the probe is a passive shell).
local function build_typed_gui(player, probe)
  local un = probe.unit_number
  destroy_win(player, TYPEDWIN)
  local r = storage.typed[un] or {}
  local is_fluid_kind = (probe_main_kind(probe) == KIND.FLUID)

  local row = { type = "flow", name = "stc2-typed-row", direction = "horizontal",
    style_mods = { vertical_align = "center", horizontal_spacing = 8 } }
  table.insert(row, { type = "label", caption = { "stc2-gui.typed-resource" } })
  if is_fluid_kind then
    table.insert(row, { type = "choose-elem-button", name = TYPED_FLUID, elem_type = "fluid" })
    table.insert(row, { type = "label", caption = { "stc2-gui.lbl-temperature" },
      tooltip = { "stc2-gui.temperature-tip" } })
    table.insert(row, { type = "textfield", name = TEMP.TYPED, numeric = true,
      allow_decimal = false, allow_negative = true, tooltip = { "stc2-gui.temperature-tip" },
      text = (r.fluid and r.temperature) and tostring(r.temperature) or "",
      style_mods = { width = 60 } })
  else
    table.insert(row, { type = "choose-elem-button", name = TYPED_ELEM, elem_type = "item-with-quality" })
  end

  flib_gui.add(player.gui.screen, {
    {
      type = "frame", name = TYPEDWIN, direction = "vertical",
      { type = "flow", style = "flib_titlebar_flow", drag_target = TYPEDWIN,
        { type = "label", style = "frame_title", caption = { "entity-name.stc-typed-probe" }, ignored_by_interaction = true },
        { type = "empty-widget", style = "flib_titlebar_drag_handle", ignored_by_interaction = true },
        { type = "sprite-button", name = TYPED_CLOSE, style = "frame_action_button", sprite = "utility/close" },
      },
      { type = "frame", name = "stc2-typed-body", style = "inside_shallow_frame", direction = "vertical",
        style_mods = { padding = 12 },
        { type = "flow", name = "stc2-typed-content", direction = "vertical", style_mods = { vertical_spacing = 10, minimal_width = 260 },
          { type = "label", caption = { "stc2-gui.typed-help" }, style_mods = { single_line = false, maximal_width = 260 } },
          row,
          { type = "flow", name = "stc2-typed-cat-row", direction = "horizontal",
            style_mods = { vertical_align = "center", horizontal_spacing = 8 },
            { type = "label", caption = { "stc2-gui.typed-or-category" } },
            { type = "drop-down", name = CATUI.TYPED_DD, style_mods = { width = 180 } },
            { type = "sprite-button", name = CATUI.TYPED_EDIT, style = "tool_button",
              sprite = "utility/rename_icon", tooltip = { "stc2-gui.cat-edit-tip" },
              enabled = (r.category and CAT.get(r.category)) ~= nil },
          },
        },
      },
    },
  })

  local typed_content = player.gui.screen[TYPEDWIN]["stc2-typed-body"]["stc2-typed-content"]
  local r_row = typed_content["stc2-typed-row"]
  CATG.fill(typed_content["stc2-typed-cat-row"][CATUI.TYPED_DD], probe.force.index,
            is_fluid_kind and KIND.FLUID or KIND.ITEM, r.category)
  local pinned_cat = r.category and CAT.get(r.category)
  if is_fluid_kind then
    if not pinned_cat and r.name and prototypes.fluid[r.name] then r_row[TYPED_FLUID].elem_value = r.name end
  elseif not pinned_cat and r.name and prototypes.item[r.name] then
    r_row[TYPED_ELEM].elem_value = { name = r.name, quality = r.quality or "normal" }
  end
  local win = player.gui.screen[TYPEDWIN]
  win.force_auto_center()
  player.opened = win
end

-- ===========================================================================
-- GUI helpers
-- ===========================================================================
local function gui_state(event)
  return GHOST.main(storage.guis[event.player_index])
end

local function refresh_and_update(player, state)
  if state.ghost then GHOST.save(state) else refresh(state) end
  update_open(player, state)
end

function GHOST.open_main(player, ghost)
  local st = core.default_state(ghost)
  st.ghost = true
  core.apply_config(st, ghost.tags and ghost.tags.stc2)
  storage.ghost_mains[ghost.unit_number] = st
  storage.guis[player.index] = ghost.unit_number
  GHOST.sweep()
  build_base_gui(player, st)
  if storage.stopcfg_pref[player.index] then build_stop_gui(player, st, true) end
  if storage.netcfg_pref[player.index]  then build_net_gui(player, st, true) end
  update_open(player, st)
end

function GHOST.open_typed(player, ghost)
  local un = ghost.unit_number
  storage.ghost_typed[un] = ghost
  storage.typed[un] = CAT.typed_in(ghost.tags and ghost.tags.stc2_typed, ghost.force.index)
  storage.typed_guis[player.index] = un
  GHOST.sweep()
  build_typed_gui(player, ghost)
end

-- ===========================================================================
-- Global overview screen
--
-- A screen-anchored window listing every STC module in the game: one row per
-- module (icons, an inline-editable wagon picker, up to 4 per-probe fill bars,
-- and a station-call dot), a left filter column (type / resource / direction /
-- storage), and a per-row "eye" that closes the overview, focuses the module
-- and opens its GUI. Read-only except the wagon picker. Data source is
-- storage.mains (unit_number -> state); refreshed by the tick loop while open.
-- ===========================================================================

-- The player's current filter selection, with sane defaults.
local function ov_filters(pi)
  local f = storage.overview_filters[pi]
  if not f then
    f = { type = "all", resource = nil, direction = "all", storage = "all" }
    storage.overview_filters[pi] = f
  end
  -- Invariant: the resource picker only exists once a Type is chosen, so a resource
  -- filter with Type=all would silently narrow the list with no visible control to
  -- clear it. Drop it rather than filter on something invisible.
  if f.type ~= "item" and f.type ~= "fluid" then f.resource, f.category = nil, nil end
  if f.category and not CAT.get(f.category) then f.category = nil end
  return f
end

-- The categories a module works for: a single module's, or those its typed
-- probes are pinned to.
local function module_categories(state)
  if not is_multi(state) then
    return (state.cat_mode and state.category) and { state.category } or {}
  end
  local out = {}
  for _, p in pairs(state.typed_probes or {}) do
    local r = p.valid and storage.typed[p.unit_number]
    if r and r.category then out[#out + 1] = r.category end
  end
  return out
end

-- The good name(s) a module tracks: the single main's icon, or the multi's goods.
local function module_goods(state)
  if is_multi(state) then
    local out = {}
    for _, g in ipairs(state.goods or {}) do if g.name then out[#out + 1] = g.name end end
    return out
  end
  return state.icon and { state.icon } or {}
end

-- Does `state` pass the player's filters?
local function ov_matches(state, f)
  local skind = (state.kind == KIND.FLUID) and "fluid" or "item"
  if f.type ~= "all" and f.type ~= skind then return false end
  if f.direction ~= "all" and state.direction ~= f.direction then return false end
  if f.storage == "yes" and not state.storage then return false end
  if f.storage == "no"  and state.storage then return false end
  local cats = (f.resource or f.category) and module_categories(state) or {}
  if f.category then
    local hit = false
    for _, id in ipairs(cats) do if id == f.category then hit = true; break end end
    if not hit then return false end
  end
  -- A good also finds the modules of the categories it belongs to.
  if f.resource then
    local hit = false
    for _, name in ipairs(module_goods(state)) do if name == f.resource then hit = true; break end end
    for _, id in ipairs(cats) do
      if hit then break end
      hit = CAT.has_member(id, f.resource)
    end
    if not hit then return false end
  end
  return true
end

-- Modules passing the filters, sorted by unit_number for a stable row order.
local function ov_filtered_modules(f)
  local list = {}
  for un, state in pairs(storage.mains) do
    if state.entity and state.entity.valid and ov_matches(state, f) then
      list[#list + 1] = { un = un, state = state }
    end
  end
  table.sort(list, function(a, b) return a.un < b.un end)
  return list
end

-- Bars shown on a module row, as a list of { ratio, name, kind }:
--   * multi module -> one bar PER REQUESTED RESOURCE (aggregate fill across its
--     probes), so all tracked goods are visible at once, not just the FIFO-active
--     one. Data comes from state.eval_multi.per_good (refresh computes every good).
--   * single module -> one bar PER PROBE (each probe is one wagon of the single
--     good), from state.eval.rows (dense over state.probes).
-- ratio = stored/capacity (LOAD) or free/capacity (UNLOAD), clamped [0..1].
local function ov_bars_view(state)
  if is_multi(state) then
    local em = state.eval_multi or {}
    local kind = state.kind
    local list = {}
    for _, g in ipairs(em.per_good or {}) do
      local stored, capt = g.stored_total or 0, g.cap_total or 0
      local ratio = 0
      if capt > 0 then
        local amount = (state.direction == DIRECTION.LOAD) and stored or math.max(0, capt - stored)
        ratio = math.min(1, amount / capt)
      end
      -- keyed by resource name for a stable order (goods list order is stable too)
      list[#list + 1] = { key = g.key or g.icon or "", ratio = ratio, name = g.icon, kind = kind,
                          tag = g.category and CAT.tag(g.category) or nil }
    end
    return list
  end

  -- single: one bar per probe, sorted by probe unit_number (stable display order).
  local eval = state.eval or {}
  local rows, cap = eval.rows or {}, eval.cap
  local name, kind = state.icon, state.kind
  local cat = tracked_category(state)
  local tag = cat and CAT.tag(cat) or nil
  local list = {}
  local idx = 0
  for _, probe in ipairs(state.probes or {}) do
    if probe.valid then
      idx = idx + 1
      local r = rows[idx]
      if r then
        local ratio = 0
        if cap and cap > 0 then
          local amount = (state.direction == DIRECTION.LOAD) and (r.stored or 0)
                           or math.max(0, (r.capacity or 0) - (r.stored or 0))
          ratio = math.min(1, amount / cap)
        end
        list[#list + 1] = { key = probe.unit_number, ratio = ratio, name = name, kind = kind, tag = tag }
      end
    end
  end
  table.sort(list, function(a, b) return a.key < b.key end)
  return list
end

local function ov_bar_color(ratio)
  return (ratio >= 0.999) and { 0.3, 0.8, 0.3 } or { 0.9, 0.7, 0.2 }
end

-- Rich-text icon tag for a probe's resource (nil -> a neutral dash).
local function ov_probe_icon(entry)
  if entry.tag then return entry.tag end
  if not entry.name then return "[color=140,140,140]—[/color]" end
  return (entry.kind == KIND.FLUID) and ("[fluid=" .. entry.name .. "]") or ("[item=" .. entry.name .. "]")
end

-- Station-call indicator sprite + tooltip for a module's current state.
local function ov_call_dot(state)
  if state.error then
    return "flib_indicator_red", { "stc2-gui.ov-call-error" }
  elseif (state.trains_call or 0) > 0 then
    return "flib_indicator_green", { "stc2-gui.ov-call-yes" }
  end
  return "flib_indicator_black", { "stc2-gui.ov-call-no" }  -- neutral (no "empty" color in flib)
end

-- The resource whose train is being summoned right now (multi FIFO active request),
-- as a rich-text icon; "" when idle or not a multi module. state.icon holds the
-- active good and is cleared by refresh when nothing is active.
local function ov_active_caption(state)
  if not (is_multi(state) and (state.trains_call or 0) > 0) then return "" end
  if state.active_category then return CAT.tag(state.active_category) or "" end
  if not state.icon then return "" end
  return (state.kind == KIND.FLUID) and ("[fluid=" .. state.icon .. "]" .. TEMP.tag(state.active_temperature))
    or ("[item=" .. state.icon .. "]")
end

-- Build one module row inside the list. Read-only except the wagon picker.
local function ov_add_row(parent, entry)
  local state, un = entry.state, entry.un
  local multi = is_multi(state)

  local row = parent.add({ type = "frame", style = "bordered_frame", direction = "horizontal",
    name = "stc2-ov-row-" .. un })
  row.style.horizontally_stretchable = true
  row.style.vertical_align = "center"
  row.style.padding = 4

  -- Eye: focus the module + open its GUI.
  row.add({ type = "sprite-button", name = OV_EYE .. un, style = "tool_button",
    sprite = "utility/search_icon", tooltip = { "stc2-gui.ov-tip-eye" } })

  -- Storage marker: the warehouse icon only when the module is flagged as one
  -- (single-good, loading). Nothing otherwise. No more "Single/Multi/Storage" text.
  local mark = row.add({ type = "label", name = "stc2-ov-mark-" .. un,
    caption = state.storage and "[virtual-signal=stc2-storage]" or "" })
  mark.style.minimal_width = 24

  -- Direction arrow (load / unload). The multi module is always unloading.
  row.add({ type = "label", caption = (state.direction == DIRECTION.UNLOAD)
    and "[virtual-signal=stc2-unload]" or "[virtual-signal=stc2-load]",
    tooltip = (state.direction == DIRECTION.UNLOAD) and { "stc2-gui.ov-dir-unload" } or { "stc2-gui.ov-dir-load" } })

  -- (No standalone resource-icon block here: it duplicated the icons shown under
  -- each fill bar on the right. The per-probe columns already carry the resource.)

  -- Inline-editable wagon picker (the only editable control on this screen).
  local wagon_ok = state.wagon_type and prototypes.entity[state.wagon_type] ~= nil
  local wbtn = row.add({ type = "choose-elem-button", name = OV_WAGON .. un,
    elem_type = "entity-with-quality", elem_filters = wagon_filter(state.kind),
    tooltip = { "stc2-gui.ov-tip-wagon" } })
  wbtn.elem_value = wagon_ok and { name = state.wagon_type, quality = state.wagon_quality or "normal" } or nil

  -- Per-probe fill: one column per probe = a thin fill bar on top of that probe's
  -- resource icon. All probes fit side by side (up to 10), so nothing is hidden.
  -- The bar is stored/one-wagon-capacity (or free/capacity when unloading).
  local bars_flow = row.add({ type = "flow", direction = "horizontal", name = "stc2-ov-bars-" .. un })
  bars_flow.style.horizontal_spacing = 3
  bars_flow.style.vertical_align = "bottom"

  local view = ov_bars_view(state)
  if #view == 0 then
    bars_flow.add({ type = "label", caption = { "stc2-gui.ov-no-probe" } })
  else
    for i, e in ipairs(view) do
      local col = bars_flow.add({ type = "flow", direction = "vertical", name = "stc2-ov-col-" .. un .. "-" .. i })
      col.style.horizontal_align = "center"
      col.style.vertical_spacing = 1
      local pb = col.add({ type = "progressbar", name = "stc2-ov-bar-" .. un .. "-" .. i, value = e.ratio })
      pb.style.width = 28
      pb.style.color = ov_bar_color(e.ratio)
      col.add({ type = "label", caption = ov_probe_icon(e) })
    end
  end

  -- Spacer so the "calling" marker + dot sit on the right.
  local spacer = row.add({ type = "empty-widget" })
  spacer.style.horizontally_stretchable = true

  -- Which train is being called right now: on a multi module the active FIFO
  -- request names the resource whose train is summoned. Show its icon next to the
  -- dot (empty when idle / not a multi). Updated in place each tick.
  local act = row.add({ type = "label", name = "stc2-ov-active-" .. un, caption = ov_active_caption(state),
    tooltip = { "stc2-gui.ov-active" } })
  act.style.minimal_width = 20

  -- Station-call dot: green when calling a train, red on error, grey otherwise.
  local dot, tip = ov_call_dot(state)
  row.add({ type = "sprite", name = "stc2-ov-dot-" .. un, sprite = dot, tooltip = tip,
    style_mods = { size = 16, stretch_image_to_widget_size = true } })
end

-- Update only the volatile bits of an existing row in place (fill bar values and
-- the call dot), WITHOUT destroying the row or its wagon picker. Called every tick
-- while open, so it must never touch the choose-elem-button. The per-probe icons
-- and the probe count are structural -> a change there bumps the signature and
-- triggers a full rebuild instead.
local function ov_update_row(row, entry)
  local state, un = entry.state, entry.un
  local bars = row["stc2-ov-bars-" .. un]
  if bars and bars.valid then
    local view = ov_bars_view(state)
    for i, e in ipairs(view) do
      local col = bars["stc2-ov-col-" .. un .. "-" .. i]
      local pb  = col and col.valid and col["stc2-ov-bar-" .. un .. "-" .. i]
      if pb and pb.valid then
        pb.value = e.ratio
        pb.style.color = ov_bar_color(e.ratio)
      end
    end
  end
  local act = row["stc2-ov-active-" .. un]
  if act and act.valid then act.caption = ov_active_caption(state) end
  local dot = row["stc2-ov-dot-" .. un]
  if dot and dot.valid then
    local sprite, tip = ov_call_dot(state)
    dot.sprite = sprite
    dot.tooltip = tip
  end
end

-- A stable signature of the rows currently displayed. When it changes (module
-- added/removed, probe count changed, a probe's resource changed, direction or
-- storage flag flipped), the list is rebuilt; otherwise a cheap in-place value
-- update is enough. Includes everything ov_add_row lays out structurally.
local function ov_signature(modules)
  local parts = {}
  for _, e in ipairs(modules) do
    local view = ov_bars_view(e.state)
    local names = {}
    for _, p in ipairs(view) do names[#names + 1] = p.name or "-" end
    parts[#parts + 1] = e.un .. ":" .. (e.state.direction or "") .. ":"
      .. (e.state.storage and "s" or "") .. ":" .. table.concat(names, ",")
  end
  return table.concat(parts, "|")
end

-- Refresh the list: rebuild it only when the displayed set/shape changed (so an
-- open wagon picker and the scroll position survive the per-tick refresh);
-- otherwise update the volatile fields of the existing rows in place.
local function ov_populate(player)
  local win = player.gui.screen[OVERVIEW]
  if not (win and win.valid) then return end
  local list = win["stc2-ov-body"]["stc2-ov-cols"]["stc2-ov-right"][OV_LIST]
  if not (list and list.valid) then return end
  local f = ov_filters(player.index)
  local modules = ov_filtered_modules(f)
  local sig = ov_signature(modules)

  if storage.overview_sig[player.index] == sig and list["stc2-ov-row-" .. (modules[1] and modules[1].un or 0)] then
    for _, entry in ipairs(modules) do
      local row = list["stc2-ov-row-" .. entry.un]
      if row and row.valid then ov_update_row(row, entry) end
    end
    return
  end

  storage.overview_sig[player.index] = sig
  list.clear()
  if #modules == 0 then
    list.add({ type = "label", caption = { "stc2-gui.ov-empty" } })
    return
  end
  for _, entry in ipairs(modules) do ov_add_row(list, entry) end
end

-- Which picker the resource filter shows, driven by the Type filter above: "item"
-- when Type=Solid, "fluid" when Type=Liquid, "none" when Type=All (no strictly
-- typed picker can exclude virtual signals for a mixed set, so the picker is hidden
-- until the player narrows the type).
local function ov_res_picker_kind(f)
  if f.type == "fluid" then return "fluid" end
  if f.type == "item"  then return "item"  end
  return "none"
end

-- Preselect value for the item picker (nil unless the stored resource is an item).
local function ov_res_item_value(f)
  return (f.resource and prototypes.item[f.resource]) and { name = f.resource, quality = "normal" } or nil
end

-- Preselect value for the fluid picker (nil unless the stored resource is a fluid).
local function ov_res_fluid_value(f)
  return (f.resource and prototypes.fluid[f.resource]) and f.resource or nil
end

local function build_overview_gui(player)
  destroy_win(player, OVERVIEW)
  local f = ov_filters(player.index)

  local function radio_row(parent_children, name, options, current, cap_prefix)
    local flow = { type = "flow", name = name, direction = "vertical",
      style_mods = { vertical_spacing = 2 } }
    for _, opt in ipairs(options) do
      flow[#flow + 1] = { type = "radiobutton", name = name .. "-" .. opt, state = (current == opt),
        caption = { cap_prefix .. opt } }
    end
    parent_children[#parent_children + 1] = flow
  end

  local left_children = {}
  left_children[#left_children + 1] = { type = "label", style = "caption_label", caption = { "stc2-gui.ov-f-type" } }
  radio_row(left_children, OV_F_TYPE, OV_TYPES, f.type, "stc2-gui.ov-type-")
  left_children[#left_children + 1] = { type = "line" }
  left_children[#left_children + 1] = { type = "label", style = "caption_label", caption = { "stc2-gui.ov-f-res" } }
  -- Resource picker, shown ONLY once a Type is chosen (Solid -> item picker,
  -- Liquid -> fluid picker). With Type=All there is no single strictly-typed picker
  -- that excludes virtual signals, so we hide it and prompt to pick a type first.
  -- Empty picker = all resources of that type.
  local rkind = ov_res_picker_kind(f)
  if rkind == "item" or rkind == "fluid" then
    left_children[#left_children + 1] = { type = "flow", direction = "horizontal",
      style_mods = { vertical_align = "center", horizontal_spacing = 6 },
      { type = "choose-elem-button", name = OV_F_RES,
        elem_type = (rkind == "item") and "item-with-quality" or "fluid",
        elem_value = (rkind == "item") and ov_res_item_value(f) or ov_res_fluid_value(f) },
      { type = "label", caption = { "stc2-gui.ov-res-hint" }, style_mods = { font_color = { 0.7, 0.7, 0.7 } } },
    }
    local items, ids, index = { { "stc2-gui.ov-cat-all" } }, {}, 1
    for _, c in ipairs(CAT.list(player.force.index, rkind)) do
      local sprite = CAT.sprite(c.id)
      items[#items + 1] = (sprite and ("[img=" .. sprite .. "] ") or "") .. c.name
      ids[#ids + 1] = c.id
      if c.id == f.category then index = #items end
    end
    left_children[#left_children + 1] = { type = "drop-down", name = CATUI.OV_FILTER,
      items = items, selected_index = index, tags = { ids = ids },
      style_mods = { maximal_width = 170 }, tooltip = { "stc2-gui.ov-cat-tip" } }
  else
    left_children[#left_children + 1] = { type = "label", caption = { "stc2-gui.ov-res-pick-type" },
      style_mods = { font_color = { 0.6, 0.6, 0.6 }, single_line = false, maximal_width = 170 } }
  end
  left_children[#left_children + 1] = { type = "line" }
  left_children[#left_children + 1] = { type = "label", style = "caption_label", caption = { "stc2-gui.ov-f-dir" } }
  radio_row(left_children, OV_F_DIR, OV_DIRS, f.direction, "stc2-gui.ov-dir-")
  left_children[#left_children + 1] = { type = "line" }
  left_children[#left_children + 1] = { type = "label", style = "caption_label", caption = { "stc2-gui.ov-f-store" } }
  radio_row(left_children, OV_F_STORE, OV_STORES, f.storage, "stc2-gui.ov-store-")

  -- A frame can't carry vertical_spacing (that is a Flow/Table style prop); wrap
  -- the filter controls in a vertical flow inside the frame instead.
  local left_flow = { type = "flow", name = "stc2-ov-left-flow", direction = "vertical",
    style_mods = { vertical_spacing = 6 } }
  for _, c in ipairs(left_children) do left_flow[#left_flow + 1] = c end
  local left = { type = "frame", name = "stc2-ov-left", style = "inside_shallow_frame_with_padding",
    direction = "vertical", style_mods = { width = 190 },
    left_flow }

  flib_gui.add(player.gui.screen, {
    {
      type = "frame", name = OVERVIEW, direction = "vertical",
      style_mods = { maximal_height = 760 },
      { -- titlebar
        type = "flow", style = "flib_titlebar_flow", drag_target = OVERVIEW,
        { type = "label", style = "frame_title", caption = { "stc2-gui.ov-title" }, ignored_by_interaction = true },
        { type = "empty-widget", style = "flib_titlebar_drag_handle", ignored_by_interaction = true },
        { type = "sprite-button", name = OV_CLOSE, style = "frame_action_button", sprite = "utility/close" },
      },
      {
        type = "frame", name = "stc2-ov-body", style = "inside_shallow_frame", direction = "vertical",
        style_mods = { padding = 8 },
        {
          type = "flow", name = "stc2-ov-cols", direction = "horizontal",
          style_mods = { horizontal_spacing = 8 },
          left,
          {
            type = "frame", name = "stc2-ov-right", style = "deep_frame_in_shallow_frame",
            direction = "vertical", style_mods = { width = 620 },
            {
              type = "scroll-pane", name = OV_LIST, direction = "vertical",
              horizontal_scroll_policy = "never", vertical_scroll_policy = "auto",
              style_mods = { padding = 6, vertically_stretchable = true, minimal_height = 300 },
            },
          },
        },
      },
    },
  })

  local win = player.gui.screen[OVERVIEW]
  storage.overview_guis[player.index] = true
  ov_populate(player)
  -- Grow the window with the module count (no native drag-resize in 2.0): cap at
  -- ~88% of the player's screen height; the scroll-pane takes over beyond that.
  local res = player.display_resolution
  local scale = player.display_scale or 1
  local screen_h = res and (res.height / scale) or 900
  win.style.maximal_height = math.floor(screen_h * 0.88)
  win.force_auto_center()
  player.opened = win  -- let ESC close it (the wagon picker's own picker is handled in on_gui_closed)
end

local function close_overview(player)
  storage.overview_guis[player.index] = nil
  storage.overview_sig[player.index] = nil  -- next open rebuilds from scratch
  -- Filters are deliberately NOT remembered. Restoring them could resurrect a
  -- resource filter whose picker is hidden (the picker only exists once a Type is
  -- chosen), leaving the list filtered on something the player can neither see nor
  -- clear. Reopening always starts from "show everything", which is predictable.
  storage.overview_filters[player.index] = nil
  destroy_win(player, OVERVIEW)
end

local function toggle_overview(player)
  ensure_storage()
  if player.gui.screen[OVERVIEW] then
    close_overview(player)
  else
    build_overview_gui(player)
  end
end

-- ===========================================================================
-- GUI events
-- ===========================================================================
local function close_gui(player)
  storage.guis[player.index] = nil
  destroy_win(player, WINDOW)
  destroy_win(player, STOPCFG)
  destroy_win(player, MONITOR)
  destroy_win(player, NETCFG)
  CATG.close(player)
  GHOST.sweep()
end

local function close_typed(player)
  storage.typed_guis[player.index] = nil
  destroy_win(player, TYPEDWIN)
  CATG.close(player)
  GHOST.sweep()
end

-- A ghost was revived under the unit number of an open window: its tags have
-- just been applied, so the window would only edit a dead copy.
function GHOST.revived(un)
  if not (storage.ghost_mains[un] or storage.ghost_typed[un]) then return end
  storage.ghost_mains[un], storage.ghost_typed[un] = nil, nil
  for pi, open in pairs(storage.guis) do
    local player = open == un and game.get_player(pi)
    if player then close_gui(player) end
  end
  for pi, open in pairs(storage.typed_guis) do
    local player = open == un and game.get_player(pi)
    if player then close_typed(player) end
  end
end

-- The editor belongs to the window it was opened from and closes with it.
function CATG.close(player)
  destroy_win(player, CATUI.WIN)
  storage.cat_edit[player.index] = nil
end

-- Kind of the modules a typed probe can serve (its wired main's Type).
function CATG.probe_kind(probe)
  return (probe_main_kind(probe) == KIND.FLUID) and KIND.FLUID or KIND.ITEM
end

-- A category changed: rename the force's stops now rather than on their next
-- pass, and rebuild the picker of the window the editor came from.
function CATG.after_change(player, ctx)
  for _, st in pairs(storage.mains) do
    if st.entity and st.entity.valid and st.entity.force.index == player.force.index then refresh(st) end
  end
  local st = ctx.main and GHOST.main(ctx.main)
  if st and storage.guis[player.index] == ctx.main then
    GHOST.save(st)
    build_base_gui(player, st)
    update_open(player, st)
  end
  local probe = ctx.probe and GHOST.probe(ctx.probe)
  if probe and probe.valid and storage.typed_guis[player.index] == ctx.probe then
    GHOST.save_typed(ctx.probe)
    build_typed_gui(player, probe)
  end
end

function CATG.save(player)
  local ctx, content = storage.cat_edit[player.index], CATG.content(player)
  if not (ctx and content) then return end
  local tbl  = content.children[2]
  local name = tbl[CATUI.NAME].text
  local icon = tbl[CATUI.ICON].elem_value
  local members = CATG.read_members(player)
  local id, err
  if ctx.id then
    local ok
    ok, err = CAT.update(ctx.id, name, icon, members)
    id = ok and ctx.id or nil
  else
    id, err = CAT.create(player.force.index, name, icon, ctx.kind, members)
  end
  if not id then
    CATG.message(player, { err })
    return
  end
  -- A new category is taken at once by the window it was created from.
  if not ctx.id then
    local st = ctx.main and GHOST.main(ctx.main)
    if st then
      st.category, st.storage, st.cat_mode, st.icon = id, false, true, nil
    elseif ctx.probe then
      storage.typed[ctx.probe] = { category = id, fluid = ctx.kind == KIND.FLUID }
    end
  end
  CATG.close(player)
  CATG.after_change(player, ctx)
end

-- Deleting asks twice, the second time with the number of stops it would strip.
function CATG.delete(player)
  local ctx = storage.cat_edit[player.index]
  if not (ctx and ctx.id) then return end
  if not ctx.confirm then
    ctx.confirm = true
    CATG.message(player, { "stc2-gui.cat-delete-confirm", tostring(CAT.stop_count(ctx.id)) })
    return
  end
  CAT.delete(ctx.id)
  CATG.close(player)
  CATG.after_change(player, ctx)
end

-- Changing the icon renames every stop of the category: say how many first.
function CATG.icon_changed(player)
  local ctx, content = storage.cat_edit[player.index], CATG.content(player)
  if not (ctx and ctx.id and content) then return end
  local c = CAT.get(ctx.id)
  local icon = content.children[2][CATUI.ICON].elem_value
  if c and icon and not CAT.same_icon(c.icon, icon) then
    CATG.message(player, { "stc2-gui.cat-icon-warn", tostring(CAT.stop_count(ctx.id)) })
  else
    CATG.message(player, "")
  end
end

-- Picker on the module window.
function CATG.select_module(player, state, dd)
  local pick = CATG.pick(dd)
  if pick == "new" then
    CATG.fill(dd, state.entity.force.index, state.kind, state.category)
    CATG.open(player, { kind = state.kind, main = state.entity.unit_number })
    return
  end
  state.category = (pick ~= "none") and pick or nil
  if state.category then state.storage = false end
  refresh_and_update(player, state)
end

function CATG.edit_module(player, state)
  if not CAT.get(state.category) then return end
  CATG.open(player, { id = state.category, kind = state.kind, main = state.entity.unit_number })
end

-- Good / category switch of a single module: switching drops the other choice.
function CATG.set_mode(player, state, on)
  state.cat_mode = on
  local cfg = player.gui.screen[WINDOW]["stc2-body"][CONTENT][CONFIG]
  if on then
    state.icon, state.icon_quality, state.storage = nil, "normal", false
    cfg["stc2-good-flow"][ITEMBTN].elem_value = nil
    cfg["stc2-good-flow"][FLUIDBTN].elem_value = nil
  else
    state.category = nil
    CATG.close(player)
    CATG.fill(cfg["stc2-cat-flow"][CATUI.DD], state.entity.force.index, state.kind, nil)
  end
  refresh_and_update(player, state)
end

-- Picker on the typed-probe window: a category or a good, never both.
function CATG.select_typed(player, dd)
  local un = storage.typed_guis[player.index]
  local probe = GHOST.probe(un)
  if not (probe and probe.valid) then return end
  local kind = CATG.probe_kind(probe)
  local r = storage.typed[un] or {}
  local pick = CATG.pick(dd)
  if pick == "new" then
    CATG.fill(dd, probe.force.index, kind, r.category)
    CATG.open(player, { kind = kind, probe = un })
    return
  end
  if pick == "none" then
    if r.category then storage.typed[un] = {} end
  else
    storage.typed[un] = { category = pick, fluid = kind == KIND.FLUID }
  end
  GHOST.save_typed(un)
  build_typed_gui(player, probe)
end

function CATG.edit_typed(player)
  local un = storage.typed_guis[player.index]
  local probe = GHOST.probe(un)
  local r = un and storage.typed[un]
  if not (probe and probe.valid and r and CAT.get(r.category)) then return end
  CATG.open(player, { id = r.category, kind = CATG.probe_kind(probe), probe = un })
end


return {
  CATG = CATG,
  GHOST = GHOST,
  close_typed = close_typed,
  build_base_gui = build_base_gui,
  build_monitor_gui = build_monitor_gui,
  build_net_gui = build_net_gui,
  build_overview_gui = build_overview_gui,
  build_stop_gui = build_stop_gui,
  build_typed_gui = build_typed_gui,
  close_gui = close_gui,
  close_overview = close_overview,
  destroy_win = destroy_win,
  gui_state = gui_state,
  mon_unit_pref = mon_unit_pref,
  ov_filters = ov_filters,
  ov_populate = ov_populate,
  refresh_and_update = refresh_and_update,
  reposition_secondaries = reposition_secondaries,
  toggle_overview = toggle_overview,
  update_monitor = update_monitor,
  update_net = update_net,
  update_open = update_open,
  update_stop = update_stop,
}
