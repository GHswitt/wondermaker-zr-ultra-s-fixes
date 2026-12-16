-- SPDX-License-Identifier: GPL-3.0-or-later
-- Spare tools: a home tile and a page for SET_SPARE_TOOL (tool_swap.cfg on the printer).
-- Everything shown is what Klipper reports: spare_tN, thr_number and current_extruder in
-- save_variables, and the two filament sensors per tool that _SPARE_RUNOUT checks before
-- it switches. Colors and materials are the ones set in HelixScreen, which stores them in
-- Moonraker's database (lane_data). t and s are physical tools counted from 0, as in the
-- macro; what the user reads goes through label().

local MAX_TOOLS = 4 -- rows in ui/spare-tool__page.xml

local tile_text = helix.subject.string("tile", "--")
local tile_set = helix.subject.int("tile_set", 0)
local count = helix.subject.int("count", 0)

local rows = {}
for t = 0, MAX_TOOLS - 1 do
    rows[t] = {
        spare = helix.subject.int("spare" .. t, -1),
        note = helix.subject.string("note" .. t, ""),
        warn = helix.subject.int("warn" .. t, 0),
        material = helix.subject.string("material" .. t, ""),
        warn_text = helix.subject.string("warntext" .. t, ""),
        sending = false,
        badge = helix.canvas("badge" .. t),
        off = helix.canvas("off" .. t),
        block = {}, -- [s] = 1 when s holds another material
    }
    for s = 0, MAX_TOOLS - 1 do
        if s ~= t then rows[t].block[s] = helix.subject.int(("block%d_%d"):format(t, s), 0) end
    end
end
local pairs_canvas = helix.canvas("pairs")

local vars = {}     -- save_variables.variables
local detected = {} -- [sensor object] = filament_detected
local lanes = {}    -- [t] = {material =, r =, g =, b =}, each nil while not set in HelixScreen

local function toolhead_sensor(t) return "filament_switch_sensor filament" .. t end
local function hub_sensor(t) return "filament_switch_sensor path_" .. t end

-- Tool numbers as the rest of the screen shows them: from 0 or from 1, by HelixScreen's own
-- setting "Number slots from 0" (number_lanes_from_zero, stored per printer).
local from_zero = false
local function label(t) return tostring(from_zero and t or t + 1) end

-- nil while a sensor has not reported
local function has_filament(t)
    local a, b = detected[toolhead_sensor(t)], detected[hub_sensor(t)]
    if a == nil or b == nil then return nil end
    return a and b
end

local function tool_count()
    return math.min(math.tointeger(tonumber(vars.thr_number)) or 0, MAX_TOOLS)
end

local function spare_of(t)
    return math.tointeger(tonumber(vars["spare_t" .. t])) or -1
end

local function material(t) return lanes[t] and lanes[t].material end

-- A spare must hold the same material. Unknown materials are the user's call.
local function other_material(t, s)
    local a, b = material(t), material(s)
    return a ~= nil and b ~= nil and a:upper() ~= b:upper()
end

-- Fills a circle with any color. A canvas takes only named colors, so this paints black and
-- over it a primary, a secondary and white, each at the opacity that leaves its share.
local function fill_circle(c, x, y, radius, color)
    local ch = {{color.r / 255, "red", "cyan"}, {color.g / 255, "green", "magenta"}, {color.b / 255, "blue", "yellow"}}
    table.sort(ch, function(a, b) return a[1] > b[1] end)
    local high, mid, low = ch[1][1], ch[2][1], ch[3][1]
    local function paint(name, share, rest)
        local opa = rest > 0 and math.floor(100 * share / rest + 0.5) or 0
        if opa > 0 then c:circle(x, y, radius, {fill = "spare-tool__" .. name, opa = opa}) end
    end
    paint("black", 1, 1)
    paint(ch[1][2], high - mid, 1 - mid)
    paint(ch[3][3], mid - low, 1 - low) -- the color without the lowest channel
    paint("white", low, 1)
end

-- The number of tool t on its filament color, or in a plain ring while the color is unknown.
-- off: the ring, muted, for a spare that cannot be chosen.
local function draw_badge(c, x, y, radius, t, font, off)
    local color, ink = lanes[t], off and "text_muted" or "text"
    if color and color.r and not off then
        fill_circle(c, x, y, radius, color)
        local luma = 0.299 * color.r + 0.587 * color.g + 0.114 * color.b
        ink = luma > 140 and "spare-tool__black" or "spare-tool__white"
    end
    c:arc(x, y, radius, 0, 360, {color = "text_muted"}) -- a circle with only a border fills white
    -- Lua can measure only widths. In the app's font a digit is 0.572 em wide and its middle
    -- lies 0.71 em below the top of the line.
    local str = label(t)
    local em = helix.ui.text_width("0000000000", font) / 5.72
    c:text(x - helix.ui.text_width(str, font) / 2, y - 0.71 * em, str, {font = font, color = ink})
end

local function draw_badges()
    local w, h = rows[0].badge:size() -- all badges have one size
    if w == 0 or h == 0 then return end
    for t = 0, MAX_TOOLS - 1 do
        for _, off in ipairs({false, true}) do
            local c = off and rows[t].off or rows[t].badge
            draw_badge(c, w / 2, h / 2, math.min(w, h) / 2 - 1, t, "body", off)
            c:commit()
        end
    end
end

-- Home tile: one "1 > 3" per line, from three spares on two per line.
local set = {} -- list of {t, s}
local function draw_pairs()
    local w, h = pairs_canvas:size()
    if w == 0 or h == 0 then return end
    local per_line = #set > 2 and 2 or 1
    local lines = math.max(math.ceil(#set / per_line), 1)
    local arrow = helix.ui.text_width(">", "xs")
    local em = helix.ui.text_width("0000000000", "xs") / 5.72
    local radius = math.min(13, (h / lines - 3) / 2, (w / per_line - arrow - 10) / 4)
    for i, p in ipairs(set) do
        local col, line = (i - 1) % per_line, (i - 1) // per_line
        local x = w * (col + 0.5) / per_line
        local y = h / 2 + (line - (lines - 1) / 2) * (2 * radius + 3)
        local dx = radius + arrow / 2 + 2
        draw_badge(pairs_canvas, x - dx, y, radius, p[1], "xs")
        pairs_canvas:text(x - arrow / 2, y - 0.71 * em, ">", {font = "xs"})
        draw_badge(pairs_canvas, x + dx, y, radius, p[2], "xs")
    end
    pairs_canvas:commit()
end

local function render()
    local n = tool_count()
    local mounted = math.tointeger(tonumber(vars.current_extruder))
    set = {}
    for t = 0, MAX_TOOLS - 1 do
        local r = rows[t]
        local s = spare_of(t)
        local loaded = has_filament(t)
        local note = loaded and "Filament loaded" or loaded == false and "No filament" or "Filament unknown"
        if r.sending then note = "Waiting for the printer" end
        local mat = material(t)
        r.material:set(t == mounted and (mat and mat .. ", mounted" or "Mounted") or mat or "No material set")
        r.note:set(note)
        r.spare:set(s)
        for other, subject in pairs(r.block) do subject:set(other_material(t, other) and 1 or 0) end
        local warn = ""
        if t < n and s >= 0 then
            if has_filament(s) == false then
                warn = ("Tool %s is empty"):format(label(s))
            elseif other_material(t, s) then
                warn = ("Tool %s has %s"):format(label(s), material(s))
            end
        end
        r.warn_text:set(warn)
        r.warn:set(warn ~= "" and 1 or 0)
        if t < n and s >= 0 then set[#set + 1] = {t, s} end
    end
    count:set(n)
    tile_set:set(#set > 0 and 1 or 0)
    tile_text:set(n == 0 and "--" or "None set")
    draw_badges()
    draw_pairs()
end

rows[0].badge:on_size(draw_badges)
pairs_canvas:on_size(draw_pairs)

local objects = {save_variables = {"variables"}}
for t = 0, MAX_TOOLS - 1 do
    objects[toolhead_sensor(t)] = {"filament_detected"}
    objects[hub_sensor(t)] = {"filament_detected"}
end

helix.moonraker.subscribe(objects, function(status, snapshot)
    if snapshot then vars, detected = {}, {} end
    for object, fields in pairs(status) do
        if object == "save_variables" then
            if type(fields.variables) == "table" then vars = fields.variables end
        elseif fields.filament_detected ~= nil then
            detected[object] = fields.filament_detected
        end
    end
    render()
end)

-- A plugin cannot read an app setting, but HelixScreen keeps its settings in Moonraker's
-- config folder. Read again whenever the tile or the page comes up, so a change shows then.
-- This needs the moonraker_write permission (downloads are behind it); nothing is written.
local function read_numbering()
    local body, err = helix.moonraker.download("config", "helixscreen/settings.json")
    local settings = body and helix.json.decode(body)
    if type(settings) ~= "table" then
        helix.log.warn("numbering setting not read: " .. tostring(err))
        return
    end
    local printer = (settings.printers or {})[settings.active_printer_id or "default"] or {}
    from_zero = (printer.ams or {}).number_lanes_from_zero == true
    render()
end

-- filament_type is the material as chosen; material is its nearest OrcaSlicer name. Reading
-- the database is behind moonraker_write, too.
local function read_lanes()
    local doc, err = helix.moonraker.call("server.database.get_item", {namespace = "lane_data"})
    doc = type(doc) == "table" and doc.result or doc -- v1.1.3 passes the whole RPC message
    if type(doc) ~= "table" or type(doc.value) ~= "table" then
        helix.log.warn("colors and materials not read: " .. tostring(err))
        return
    end
    local found = {}
    for _, rec in pairs(doc.value) do
        local t = type(rec) == "table" and math.tointeger(tonumber(rec.lane))
        if t and t >= 0 and t < MAX_TOOLS then
            local lane = {}
            for _, m in ipairs({rec.filament_type or false, rec.material or false}) do
                if type(m) == "string" and m ~= "" then lane.material = lane.material or m end
            end
            local r, g, b = tostring(rec.color):match("^#(%x%x)(%x%x)(%x%x)")
            if r then lane.r, lane.g, lane.b = tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) end
            found[t] = lane
        end
    end
    lanes = found
    render()
end

local function refresh()
    read_numbering()
    read_lanes()
end

helix.widget("tile", {on_activate = refresh})

helix.ui.on("open", function()
    helix.ui.overlay("spare-tool__page")
    refresh()
end)

-- arg: "<tool>_<spare>", with "none" to clear. The row does not change by itself: the
-- subscription shows the new spare once Klipper has stored it.
helix.ui.on("set", function(arg)
    local t, s = (arg or ""):match("^(%d)_(%w+)$")
    t, s = tonumber(t), s == "none" and -1 or tonumber(s)
    local r = rows[t]
    if not r or not s or r.sending or s == spare_of(t) or other_material(t, s) then return end
    r.sending = true
    render()
    local ok, err = helix.gcode(("SET_SPARE_TOOL T=%d SPARE=%d"):format(t, s))
    r.sending = false
    render()
    if not ok then
        helix.ui.toast(("Tool %s: spare not set. %s"):format(label(t), tostring(err)), "error")
    end
end)

render()
refresh()
