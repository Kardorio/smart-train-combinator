-- Smart Train Combinator - shared constants: entity names, enums, GUI element names.


local MAIN  = "smart-train-combinator"
local MULTI = "stc-multi"
local PROBE = "stc2-buffer-probe"
local TYPED = "stc-typed-probe"  -- resource-pinned probe (multi "independent buffer" mode)
local POWER = "stc2-power"       -- hidden always-on consumer glued onto each main

local MAX_GOODS = 10  -- multi-resource module: max simultaneously tracked goods

local DIRECTION = { LOAD = "load", UNLOAD = "unload" }
local KIND      = { ITEM = "item", FLUID = "fluid" }

-- A main is "multi" (the FIFO multi-resource dispatcher) when its entity is the
-- MULTI prototype. Everything else (the classic single-good main) is not.
-- A ghost's state (window opened on a ghost) carries the ghost as its entity.
local function is_multi(state)
  local e = state.entity
  if not (e and e.valid) then return false end
  local n = e.name
  if n == MULTI then return true end
  return n == "entity-ghost" and e.ghost_name == MULTI
end

local ITEM_STORAGE_TYPES = {
  ["container"]          = true,
  ["logistic-container"] = true,
  ["linked-container"]   = true,
}

local W = defines.wire_connector_id
-- One group per wire COLOUR. The network walk runs one BFS per group and unions
-- the results, so it never hops from a red wire to a green one through an
-- entity: a green wire between two red networks belongs to whoever owns that
-- green network, it is NOT a bridge. This matches Factorio's own semantics
-- (an entity is wired to the main iff it shares a red OR green circuit
-- network with it).
local LEASH_CONNECTORS = {
  { W.circuit_red,   W.combinator_output_red },
  { W.circuit_green, W.combinator_output_green },
}
local INPUT_CONNECTORS = {
  { W.combinator_input_red,   W.circuit_red },
  { W.combinator_input_green, W.circuit_green },
}

-- GUI element names. Three windows:
--   WINDOW  = base config (default, the player.opened one)
--   STOPCFG = train-stop config (naming, signal L, priority + signal P) - toggled
--   MONITOR = per-wagon buffer readout - toggled
local WINDOW   = "stc2-window"
local STOPCFG  = "stc2-stop"
local MONITOR  = "stc2-monitor"
local NETCFG   = "stc2-net"      -- circuit "Condition logique" window (the enable gate)
local CLOSE    = "stc2-close"
local STOP_TOGGLE = "stc2-stop-toggle"
local STOP_CLOSE  = "stc2-stop-close"
local MON_TOGGLE = "stc2-mon-toggle"
local MON_CLOSE  = "stc2-mon-close"
local NET_TOGGLE = "stc2-net-toggle"
local NET_CLOSE  = "stc2-net-close"
local NET_CONN   = "stc2-net-conn"  -- "Connecté à : N" label
-- typed-probe window (pin a resource to a probe)
local TYPEDWIN    = "stc2-typed-win"
local TYPED_ELEM  = "stc2-typed-elem"   -- item picker
local TYPED_FLUID = "stc2-typed-fluid"  -- fluid picker (mutually exclusive with item)
local TYPED_CLOSE = "stc2-typed-close"
-- Custom categories: the picker on the module and typed-probe windows, and the
-- category editor window.
local CATUI = {
  DD       = "stc2-cat-dd",
  EDIT     = "stc2-cat-edit",
  TYPED_DD = "stc2-cat-typed-dd",
  TYPED_EDIT = "stc2-cat-typed-edit",
  WIN      = "stc2-cat-win",
  NAME     = "stc2-cat-name",
  ICON     = "stc2-cat-icon",
  MSG      = "stc2-cat-msg",
  SAVE     = "stc2-cat-save",
  DEL      = "stc2-cat-del",
  CLOSE    = "stc2-cat-close",
  MEMBERS  = "stc2-cat-members",
  MEMBER   = "stc2-catm-",       -- + slot index; outside the "stc2-cat-" click prefix
  MODE_SW  = "stc2-track-sw",
  OV_FILTER = "stc2-ov-f-cat",   -- overview: category filter drop-down
}
local CONTENT  = "stc2-content"
local STATUS   = "stc2-status"
local ST_ICON  = "stc2-status-icon"
local ST_LABEL = "stc2-status-label"
local CONFIG   = "stc2-config"
local TYPE_SW  = "stc2-type"
local ITEMBTN  = "stc2-item"
local FLUIDBTN = "stc2-fluid"
local DIR_SW   = "stc2-dir-switch"
local STORAGE_CHK = "stc2-storage-chk"  -- single module: mark as evacuation->storage (name icon only)
local OUTPUT   = "stc2-output"
local SIGP     = "stc2-prio-signal"
local MAXF     = "stc2-max"
local WAGON    = "stc2-wagon"
local LINKS    = "stc2-links"
local LINK_LIM = "stc2-link-limit"
local LINK_NM  = "stc2-link-name"
local LINK_WC  = "stc2-link-wagon-count"
local LINK_PRIO = "stc2-link-prio"
local PRIO_DD  = "stc2-prio-level"
local PRIO_LBL = "stc2-prio-label"
local NAME_PREVIEW = "stc2-name-preview"
local CAP_LBL  = "stc2-cap-label"
local MON_HINT = "stc2-mon-hint"   -- "no probes wired" notice under the buffer table
local TRAINS   = "stc2-trains"
-- Monitor buffer table + arrival history element names, grouped in one table: the
-- main chunk sits near Lua's 200-local limit, so a block of related GUI names
-- shares a single local rather than taking one each.
local M = {
  TABLE = "stc2-mon-table",   -- the buffer table itself
  UNIT  = "stc2-mon-unit",    -- titlebar toggle: pressed = stacks, released = units
  FOLD  = "stc2-mon-fold-",   -- + resource index: per-resource expander button
  H_HEAD = "stc2-hist-head",  -- history: clickable header (expander + caption)
  H_FOLD = "stc2-hist-fold",  -- history: the expander button
  H_LIST = "stc2-hist-list",  -- history: the rows container
  H_LBL  = "stc2-hist-label", -- history: "Arrival history (N)" caption
}
-- multi-resource goods picker (base window, bottom block)
local GOODS_FRAME = "stc2-goods-frame"
local GOODS_TABLE = "stc2-goods-table"
local GOOD_BTN    = "stc2-good-"     -- + index 1..MAX_GOODS
-- Optional fluid temperature: GUI element names and the station-name marker.
-- One table, so each file spends a single local on it.
local TEMP = {
  MAIN  = "stc2-temp",          -- single module textfield
  LBL   = "stc2-temp-lbl",
  GOOD  = "stc2-gtemp-",        -- + index 1..MAX_GOODS (fluid multi)
  TYPED = "stc2-typed-temp",    -- typed-probe textfield
  ICON  = "[virtual-signal=signal-thermometer-red]",
}
-- A temperature is a whole number of degrees, or nil (none: the name is unchanged).
function TEMP.parse(v)
  local n = tonumber(v)
  return n and math.floor(n) or nil
end
-- Station-name segment, right after the fluid: "" without a temperature, so a
-- bay that sets none keeps the exact pre-temperature name.
function TEMP.tag(t)
  return t and (TEMP.ICON .. t) or ""
end
-- Dispatch key of a good: the same fluid at two temperatures is two resources.
function TEMP.key(name, t)
  return t and (name .. "@" .. t) or name
end
local GOODS_HINT  = "stc2-goods-hint"  -- shown in typed mode: "defined by typed probes"
-- enable gate (stop-config window)
local GATE_CHK   = "stc2-gate-chk"
local GATE_SIG   = "stc2-gate-sig"
local GATE_OP    = "stc2-gate-op"
local GATE_RMODE = "stc2-gate-rmode"  -- switch: constant (left) / signal (right)
local GATE_CONST = "stc2-gate-const"
local GATE_SIG2  = "stc2-gate-sig2"
local GATE_REQ   = "stc2-gate-active"  -- monitor: current active request label

-- Global overview screen (lists every module in the game).
local OVERVIEW      = "stc2-overview"          -- root frame (player.gui.screen)
local OV_CLOSE      = "stc2-ov-close"
local OV_LIST       = "stc2-ov-list"           -- scroll-pane holding the rows
local OV_F_TYPE     = "stc2-ov-f-type"         -- filter: type radios (all/item/fluid)
local OV_F_RES      = "stc2-ov-f-res"          -- filter: resource picker (item or fluid, per the Type filter)
local OV_F_DIR      = "stc2-ov-f-dir"          -- filter: direction radios
local OV_F_STORE    = "stc2-ov-f-store"        -- filter: storage radios
local OV_EYE        = "stc2-ov-eye-"           -- + module unit_number
local OV_WAGON      = "stc2-ov-wagon-"         -- + module unit_number
local OV_TYPES      = { "all", "item", "fluid" }
local OV_DIRS       = { "all", "load", "unload" }
local OV_STORES     = { "all", "yes", "no" }

-- Gate operator drop-down order <-> stored gate_op value.
local GATE_OPS     = { "<", ">", "=", ">=", "<=", "!=" }
local GATE_OP_CAPS = { "<", ">", "=", "≥", "≤", "≠" }  -- drop-down captions
local function gate_op_index(op)
  for i, o in ipairs(GATE_OPS) do if o == op then return i end end
  return 1
end

-- ===========================================================================
-- State
-- ===========================================================================

return {
  CATUI = CATUI,
  CAP_LBL = CAP_LBL,
  CLOSE = CLOSE,
  CONFIG = CONFIG,
  CONTENT = CONTENT,
  DIRECTION = DIRECTION,
  DIR_SW = DIR_SW,
  FLUIDBTN = FLUIDBTN,
  GATE_CHK = GATE_CHK,
  GATE_CONST = GATE_CONST,
  GATE_OP = GATE_OP,
  GATE_OPS = GATE_OPS,
  GATE_OP_CAPS = GATE_OP_CAPS,
  GATE_SIG = GATE_SIG,
  GATE_SIG2 = GATE_SIG2,
  GOODS_FRAME = GOODS_FRAME,
  GOODS_HINT = GOODS_HINT,
  GOODS_TABLE = GOODS_TABLE,
  GOOD_BTN = GOOD_BTN,
  INPUT_CONNECTORS = INPUT_CONNECTORS,
  ITEMBTN = ITEMBTN,
  ITEM_STORAGE_TYPES = ITEM_STORAGE_TYPES,
  KIND = KIND,
  LEASH_CONNECTORS = LEASH_CONNECTORS,
  LINK_LIM = LINK_LIM,
  LINK_NM = LINK_NM,
  LINK_PRIO = LINK_PRIO,
  LINK_WC = LINK_WC,
  M = M,
  MAIN = MAIN,
  MAXF = MAXF,
  MAX_GOODS = MAX_GOODS,
  MONITOR = MONITOR,
  MON_CLOSE = MON_CLOSE,
  MON_HINT = MON_HINT,
  MON_TOGGLE = MON_TOGGLE,
  MULTI = MULTI,
  NAME_PREVIEW = NAME_PREVIEW,
  NETCFG = NETCFG,
  NET_CLOSE = NET_CLOSE,
  NET_CONN = NET_CONN,
  NET_TOGGLE = NET_TOGGLE,
  OUTPUT = OUTPUT,
  OVERVIEW = OVERVIEW,
  OV_CLOSE = OV_CLOSE,
  OV_DIRS = OV_DIRS,
  OV_EYE = OV_EYE,
  OV_F_DIR = OV_F_DIR,
  OV_F_RES = OV_F_RES,
  OV_F_STORE = OV_F_STORE,
  OV_F_TYPE = OV_F_TYPE,
  OV_LIST = OV_LIST,
  OV_STORES = OV_STORES,
  OV_TYPES = OV_TYPES,
  OV_WAGON = OV_WAGON,
  POWER = POWER,
  PRIO_DD = PRIO_DD,
  PRIO_LBL = PRIO_LBL,
  PROBE = PROBE,
  SIGP = SIGP,
  STATUS = STATUS,
  STOPCFG = STOPCFG,
  STOP_CLOSE = STOP_CLOSE,
  STOP_TOGGLE = STOP_TOGGLE,
  STORAGE_CHK = STORAGE_CHK,
  ST_ICON = ST_ICON,
  ST_LABEL = ST_LABEL,
  TRAINS = TRAINS,
  TYPED = TYPED,
  TYPEDWIN = TYPEDWIN,
  TYPED_CLOSE = TYPED_CLOSE,
  TYPED_ELEM = TYPED_ELEM,
  TYPED_FLUID = TYPED_FLUID,
  TEMP = TEMP,
  TYPE_SW = TYPE_SW,
  W = W,
  WAGON = WAGON,
  WINDOW = WINDOW,
  gate_op_index = gate_op_index,
  is_multi = is_multi,
}
