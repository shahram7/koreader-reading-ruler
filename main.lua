--[[--
Kindle-style reading ruler: an undimmed band of book lines with everything
else on the page darkened.

@module koplugin.readingrulerband
--]]--

local Band = require("lib/band")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local Notification = require("ui/widget/notification")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local SETTINGS_KEY = "readingrulerband"
local TAP_ZONE_ID = "readingrulerband_tap"
local DEFAULTS = {
    enabled = false,
    band_lines = 3,
    dimming = 50,
    dim_color = "white", -- "white" or "black"
    tap_forward = true,
    tap_backward = true,
    key_move = true,
    key_step = "band", -- "band" or "line"
}

local function clampInt(value, low, high, fallback)
    value = tonumber(value)
    if not value then return fallback end
    value = math.floor(value + 0.5)
    if value < low then return low end
    if value > high then return high end
    return value
end

local ReadingRulerBand = InputContainer:extend{
    name = "readingrulerband",
}

function ReadingRulerBand:init()
    self:_loadSettings()
    self.layout = nil
    self.layout_sig = nil
    self.start = 1
    self.last_page = nil
    self._reordered = false

    self.ui.menu:registerToMainMenu(self)
    self.view:registerViewModule("readingrulerband", self)

    self.ui:registerPostInitCallback(function()
        self:_updateKeyClaim()
    end)
end

function ReadingRulerBand:_loadSettings()
    local saved = G_reader_settings:readSetting(SETTINGS_KEY, {})
    if type(saved) ~= "table" then saved = {} end
    -- Older versions had one tap_move switch; carry it over to both directions.
    local legacy_tap = saved.tap_move
    local function tapSetting(key)
        local value = saved[key]
        if value == nil then value = legacy_tap end
        if value == nil then value = DEFAULTS[key] end
        return not not value
    end
    local tap_forward = tapSetting("tap_forward")
    local tap_backward = tapSetting("tap_backward")
    if not tap_forward then
        -- Backward tapping is a sub-option of tap movement; it cannot be on alone.
        tap_backward = false
    end
    self.settings = {
        enabled = saved.enabled == true,
        band_lines = clampInt(saved.band_lines, 2, 7, DEFAULTS.band_lines),
        dimming = clampInt(saved.dimming, 0, 100, DEFAULTS.dimming),
        dim_color = saved.dim_color == "black" and "black" or "white",
        tap_forward = tap_forward,
        tap_backward = tap_backward,
        key_move = saved.key_move == nil and DEFAULTS.key_move or not not saved.key_move,
        key_step = saved.key_step == "line" and "line" or "band",
    }
end

function ReadingRulerBand:_saveSettings()
    G_reader_settings:saveSetting(SETTINGS_KEY, self.settings)
end

function ReadingRulerBand:_rows()
    return self.settings.band_lines
end

function ReadingRulerBand:_isSupported()
    local doc = self.ui.document
    if not doc or doc.provider ~= "crengine" or not self.ui.rolling then
        return false, _("Reading ruler (band) works only with reflowable books such as EPUB, FB2, and TXT.")
    end
    if not self.view or self.view.view_mode ~= "page" then
        return false, _("Switch to page mode to use the reading ruler (band).")
    end
    if doc.getVisiblePageCount and doc:getVisiblePageCount() > 1 then
        return false, _("The reading ruler (band) does not support two-page view.")
    end
    return true
end

function ReadingRulerBand:_isActive()
    return self.settings.enabled and self:_isSupported()
end

function ReadingRulerBand:_bodyGeometry()
    local width, height = Screen:getWidth(), Screen:getHeight()
    local top = 0
    local doc = self.ui.document
    if doc and doc.getHeaderHeight then
        local ok, header_height = pcall(doc.getHeaderHeight, doc)
        if ok and type(header_height) == "number" and header_height > 0 then
            top = math.min(math.floor(header_height), height)
        end
    end
    -- Text lines are collected all the way down the page: the footer height
    -- estimate can be taller than the painted footer and must not hide the
    -- page's last line from the ruler.
    local footer_top = height
    local footer = self.view and self.view.footer
    if self.view and self.view.footer_visible and footer and footer.getHeight then
        local footer_height = footer:getHeight()
        if type(footer_height) == "number" and footer_height > 0 then
            footer_top = math.min(footer_top, height - math.ceil(footer_height))
        end
    end
    if footer_top < top then footer_top = top end
    return { w = width, h = height, top = top, bottom = height, footer_top = footer_top }
end

function ReadingRulerBand:_clampStart(layout)
    if #layout.lines <= self:_rows() then
        self.start = 1
    else
        self.start = Band.clampStart(layout, self.start)
    end
end

function ReadingRulerBand:_signature(geom, page)
    local visible_pages = 1
    local doc = self.ui.document
    if doc.getVisiblePageCount then visible_pages = doc:getVisiblePageCount() end
    return table.concat({ page, geom.w, geom.h, geom.top, geom.bottom, geom.footer_top, visible_pages }, ":")
end

function ReadingRulerBand:_ensureLayout(force)
    if not self:_isSupported() then
        self.layout = nil
        self.layout_sig = nil
        return nil
    end
    local doc = self.ui.document
    local geom = self:_bodyGeometry()
    local page = doc:getCurrentPage()
    local sig = self:_signature(geom, page)
    if not force and self.layout and self.layout_sig == sig then
        self:_clampStart(self.layout)
        return self.layout
    end

    local boxes = {}
    local function addSelection(start_x, end_x)
        local ok, text = pcall(doc.getTextFromPositions, doc,
            { x = start_x, y = 0, page = page }, { x = end_x, y = geom.h }, true)
        if ok and text and text.sboxes then
            for _, box in ipairs(text.sboxes) do
                boxes[#boxes + 1] = box
            end
        elseif not ok then
            logger.warn("ReadingRulerBand: could not read page text:", text)
        end
    end
    -- A single top-left to bottom-right selection can miss a short first or last
    -- line. Probe the bottom and the top at left, centre and right, then merge
    -- all selected boxes.
    local xs = { 0, math.floor(geom.w / 2), geom.w }
    for _, end_x in ipairs(xs) do
        addSelection(0, end_x) -- start at top-left; covers the last line
    end
    for i = 2, 3 do
        addSelection(xs[i], geom.w) -- start at top-centre/top-right; covers the first line
    end

    local layout = Band.buildLayout(boxes, geom.top, geom.bottom)
    layout.page = page
    layout.w = geom.w
    layout.h = geom.h
    layout.dim_top = geom.top
    layout.dim_bottom = geom.footer_top
    self.layout = layout
    self.layout_sig = sig
    self:_clampStart(layout)
    return layout
end

function ReadingRulerBand:_requestRepaint(region)
    if region then
        UIManager:setDirty(self.view.dialog, "ui", region)
    else
        UIManager:setDirty(self.view.dialog, "ui")
    end
end

-- Only the span between the old and new band positions changes while stepping
-- within a page. Repainting that strip instead of the whole screen saves e-ink
-- work on every step.
function ReadingRulerBand:_requestBandMoveRepaint(layout, old_start, new_start, rows)
    local old_top, old_bottom = Band.bounds(layout, old_start, rows)
    local new_top, new_bottom = Band.bounds(layout, new_start, rows)
    if not old_top or not new_top then
        self:_requestRepaint()
        return
    end
    local clip_top = layout.dim_top or layout.body_top
    local clip_bottom = layout.dim_bottom or layout.body_bottom
    local top = math.max(math.min(old_top, new_top), clip_top)
    local bottom = math.min(math.max(old_bottom, new_bottom), clip_bottom)
    if bottom <= top then return end
    self:_requestRepaint(Geom:new{ x = 0, y = top, w = layout.w, h = bottom - top })
end

function ReadingRulerBand:_refresh(force_layout, skip_repaint)
    if not self:_isActive() then
        self.layout = nil
        self.layout_sig = nil
        if not skip_repaint then self:_requestRepaint() end
        return nil
    end
    local layout = self:_ensureLayout(force_layout)
    if not skip_repaint then self:_requestRepaint() end
    return layout
end

function ReadingRulerBand:_refreshIfGeometryChanged()
    if not self:_isActive() then return end
    local old_sig = self.layout_sig
    self:_ensureLayout(false)
    if self.layout_sig ~= old_sig then
        self:_requestRepaint()
    end
end

function ReadingRulerBand:paintTo(bb, x, y)
    if not self:_isActive() then return end
    local layout = self.layout
    if not layout then return end
    local opacity = self.settings.dimming / 100
    if opacity <= 0 then return end
    local dark = self.settings.dim_color == "black"
    for _, area in ipairs(Band.dimAreas(layout, self.start, self:_rows())) do
        local h = area.bottom - area.top
        if h > 0 then
            if dark then
                bb:darkenRect(x, y + area.top, layout.w, h, opacity)
            else
                bb:lightenRect(x, y + area.top, layout.w, h, opacity)
            end
        end
    end
end

function ReadingRulerBand:setEnabled(enabled)
    if enabled then
        local supported, reason = self:_isSupported()
        if not supported then
            UIManager:show(Notification:new{ text = reason, timeout = 3 })
            return
        end
    end
    if self.settings.enabled == enabled then return end

    self.settings.enabled = enabled
    self.layout = nil
    self.layout_sig = nil
    if enabled then
        self.start = 1
        self.last_page = self.ui.document:getCurrentPage()
    end
    self:_saveSettings()
    self:_updateKeyClaim()
    if enabled then
        self:_refresh(true)
    else
        self:_requestRepaint()
    end
end

-- Touch ---------------------------------------------------------------------

function ReadingRulerBand:_registerTapZone()
    if not Device:isTouchDevice() then return end
    local overrides = {}
    local has_menu_zone = false
    for id, zone in pairs(self.ui._zones or {}) do
        if id ~= TAP_ZONE_ID and zone.def and zone.def.ges == "tap" then
            overrides[#overrides + 1] = id
        end
        if (id == "readermenu_tap" or id == "readermenu_ext_tap") and zone.gs_range then
            has_menu_zone = true
        end
    end
    if not has_menu_zone then
        -- Never take over taps if the menu zones could not be identified:
        -- that could leave the reader unable to open the menu.
        logger.warn("ReadingRulerBand: menu tap zones not found; tap movement disabled")
        return
    end
    self.ui:registerTouchZones({
        {
            id = TAP_ZONE_ID,
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges) return self:_onTap(ges) end,
            overrides = overrides,
        },
    })
end

function ReadingRulerBand:_onTap(ges)
    if not self:_isActive() then return false end
    local pos = ges and ges.pos
    if not pos then return false end
    -- Look these up live: KOReader re-registers its tap zones on resize.
    local zones = self.ui._zones or {}
    for _, id in ipairs({ "readermenu_tap", "readermenu_ext_tap" }) do
        local zone = zones[id]
        if zone and zone.gs_range and zone.gs_range:match(ges) then
            return false
        end
    end

    local layout = self:_ensureLayout(false)
    local body_top = layout and (layout.dim_top or layout.body_top) or 0
    local body_bottom = layout and (layout.dim_bottom or layout.body_bottom) or Screen:getHeight()
    if pos.y < body_top or pos.y >= body_bottom then return false end

    -- Link/footnote taps have priority over the ruler, just as tap_link has
    -- priority over page turns in stock KOReader. Delegate the tap so footnote
    -- popups, highlight boxes, larger tap areas, and external-link rules all
    -- follow the reader's KOReader settings.
    if self.ui.link and self.ui.link.onTap then
        if self.ui.link:onTap(nil, ges) then
            return true
        end
    end

    -- While the ruler is active, taps on the book body never turn pages.
    -- Inside the band (or with tap movement disabled) they simply do nothing.
    local rows = self:_rows()
    if not layout or #layout.lines == 0 or #layout.lines <= rows then
        return true
    end
    local top, bottom = Band.bounds(layout, self.start, rows)
    if pos.y >= top and pos.y < bottom then return true end

    -- Taps outside the band take the same step as the previous/next page keys,
    -- including wrapping to the adjacent page at the top or bottom. Tapping
    -- above moves backward only when that option is on; otherwise it behaves
    -- like tapping below and moves forward (if forward taps are enabled).
    if not self.settings.tap_forward then
        return true
    end
    if pos.y < top and self.settings.tap_backward then
        return self:_moveStep(-1)
    end
    return self:_moveStep(1)
end

-- Hardware page / volume keys ------------------------------------------------

function ReadingRulerBand:_updateKeyClaim()
    local claim = self.settings.enabled and self.settings.key_move and self:_isSupported()
    if claim then
        self.key_events = {
            ReadingRulerBandPrev = { { { "LPgBack", "RPgBack" } }, event = "ReadingRulerBandPrev" },
            ReadingRulerBandNext = { { { "LPgFwd", "RPgFwd" } }, event = "ReadingRulerBandNext" },
        }
        self:_moveBeforeModule(self.ui.rolling)
    else
        self.key_events = {}
        if self._reordered then
            for i, module in ipairs(self.ui) do
                if module == self then
                    table.remove(self.ui, i)
                    break
                end
            end
            table.insert(self.ui, self)
            self._reordered = false
        end
    end
end

-- ReaderRolling comes before plugins in the key event chain, so sit right in
-- front of it while the band owns the page keys. Restore on release.
function ReadingRulerBand:_moveBeforeModule(module)
    if self._reordered then return end
    local own_index
    for i, item in ipairs(self.ui) do
        if item == self then own_index = i break end
    end
    if not own_index then return end
    table.remove(self.ui, own_index)
    for i, item in ipairs(self.ui) do
        if item == module then
            table.insert(self.ui, i, self)
            self._reordered = true
            return
        end
    end
    table.insert(self.ui, self)
end

function ReadingRulerBand:_moveStep(direction)
    if not self:_isActive() then return false end
    local layout = self:_ensureLayout(false)
    if not layout or #layout.lines == 0 then return false end
    self:_clampStart(layout)
    local rows = self:_rows()
    local step = self.settings.key_step == "line" and 1 or rows
    local old_start = self.start
    local new_start = Band.move(layout, old_start, rows, direction, step)
    if new_start then
        self.start = new_start
        self:_requestBandMoveRepaint(layout, old_start, new_start, rows)
        return true
    end

    self.ui:handleEvent(Event:new("GotoViewRel", direction))
    return true
end

function ReadingRulerBand:onReadingRulerBandNext()
    return self:_moveStep(1)
end

function ReadingRulerBand:onReadingRulerBandPrev()
    return self:_moveStep(-1)
end

-- Reader events ---------------------------------------------------------------

function ReadingRulerBand:_scheduleTapZoneRegistration()
    if self._tap_zone_scheduled then return end
    self._tap_zone_scheduled = true
    -- ReaderMenu, ReaderFooter and ReaderRolling register their tap zones in
    -- their own onReaderReady handlers. Register ours after all of them.
    UIManager:nextTick(function()
        self._tap_zone_scheduled = false
        if self.ui and self.ui.document then
            self:_registerTapZone()
        end
    end)
end

function ReadingRulerBand:onReaderReady()
    -- ReadSettings (which may switch the document to scroll mode) has run by now.
    self:_updateKeyClaim()
    self:_scheduleTapZoneRegistration()
    if self:_isActive() then
        self:_refresh(true)
        self.last_page = self.ui.document:getCurrentPage()
    end
end

function ReadingRulerBand:onPageUpdate(new_page)
    if not self:_isActive() then return end
    local doc = self.ui.document
    new_page = tonumber(new_page) or doc:getCurrentPage()
    local came_from = self.last_page
    self.last_page = new_page
    self.layout = nil
    self.layout_sig = nil
    self.start = 1
    local layout = self:_ensureLayout(true)
    if layout and came_from and new_page < came_from then
        -- Backward page turn: show the last full band at the bottom of that page.
        self.start = Band.lastFullStart(layout, self:_rows())
    end
    self:_requestRepaint()
end

function ReadingRulerBand:onUpdateFooter()
    self:_refreshIfGeometryChanged()
end

function ReadingRulerBand:onChangeViewMode()
    self:_updateKeyClaim()
    if self:_isActive() then
        self:_refresh(false)
        self.last_page = self.ui.document:getCurrentPage()
    else
        self:_refresh(false)
    end
end

-- Settings menu ---------------------------------------------------------------

function ReadingRulerBand:addToMainMenu(menu_items)
    menu_items.reading_ruler_band = {
        text = _("Reading ruler (band)"),
        sub_item_table = {
            {
                text = _("Enable reading ruler"),
                checked_func = function() return self.settings.enabled end,
                callback = function() self:setEnabled(not self.settings.enabled) end,
                keep_menu_open = true,
            },
            {
                text_func = function()
                    return T(_("Band height: %1 lines"), self.settings.band_lines)
                end,
                callback = function(touchmenu_instance)
                    self:_showBandHeightDialog(touchmenu_instance)
                end,
                keep_menu_open = true,
            },
            {
                text_func = function()
                    return T(_("Dimming of other lines: %1%"), self.settings.dimming)
                end,
                callback = function(touchmenu_instance)
                    self:_showDimmingDialog(touchmenu_instance)
                end,
                keep_menu_open = true,
            },
            {
                text_func = function()
                    return T(_("Color outside the band: %1"),
                        self.settings.dim_color == "black" and _("black") or _("white"))
                end,
                sub_item_table = {
                    {
                        text = _("White"),
                        checked_func = function() return self.settings.dim_color == "white" end,
                        callback = function()
                            self.settings.dim_color = "white"
                            self:_saveSettings()
                            self:_refresh(false)
                        end,
                        keep_menu_open = true,
                    },
                    {
                        text = _("Black"),
                        checked_func = function() return self.settings.dim_color == "black" end,
                        callback = function()
                            self.settings.dim_color = "black"
                            self:_saveSettings()
                            self:_refresh(false)
                        end,
                        keep_menu_open = true,
                    },
                },
            },
            {
                text = _("Tap outside the band to move forward"),
                checked_func = function() return self.settings.tap_forward end,
                callback = function()
                    self.settings.tap_forward = not self.settings.tap_forward
                    if not self.settings.tap_forward then
                        self.settings.tap_backward = false
                    end
                    self:_saveSettings()
                end,
                keep_menu_open = true,
            },
            {
                text = _("Tap above the band to move backward"),
                enabled_func = function() return self.settings.tap_forward end,
                checked_func = function()
                    return self.settings.tap_forward and self.settings.tap_backward
                end,
                callback = function()
                    if not self.settings.tap_forward then return end
                    self.settings.tap_backward = not self.settings.tap_backward
                    self:_saveSettings()
                end,
                keep_menu_open = true,
            },
            {
                text = _("Page and volume buttons move the band"),
                checked_func = function() return self.settings.key_move end,
                callback = function()
                    self.settings.key_move = not self.settings.key_move
                    self:_saveSettings()
                    self:_updateKeyClaim()
                end,
                keep_menu_open = true,
            },
            {
                text_func = function()
                    return T(_("Button step: %1"), self.settings.key_step == "line" and _("one line") or _("one band"))
                end,
                sub_item_table = {
                    {
                        text = _("One band"),
                        checked_func = function() return self.settings.key_step == "band" end,
                        callback = function()
                            self.settings.key_step = "band"
                            self:_saveSettings()
                        end,
                        keep_menu_open = true,
                    },
                    {
                        text = _("One line"),
                        checked_func = function() return self.settings.key_step == "line" end,
                        callback = function()
                            self.settings.key_step = "line"
                            self:_saveSettings()
                        end,
                        keep_menu_open = true,
                    },
                },
            },
        },
    }
end

function ReadingRulerBand:_showBandHeightDialog(touchmenu_instance)
    UIManager:show(SpinWidget:new{
        title_text = _("Band height"),
        info_text = _("Number of book lines shown clear in the band."),
        value = self.settings.band_lines,
        value_min = 2,
        value_max = 7,
        value_step = 1,
        value_hold_step = 1,
        unit = _("lines"),
        ok_text = _("Apply"),
        callback = function(spin)
            self.settings.band_lines = clampInt(spin.value, 2, 7, self.settings.band_lines)
            self:_saveSettings()
            self:_refresh(false)
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    })
end

function ReadingRulerBand:_showDimmingDialog(touchmenu_instance)
    UIManager:show(SpinWidget:new{
        title_text = _("Dimming of other lines"),
        info_text = _("0% leaves the other lines unchanged; 100% hides them."),
        value = self.settings.dimming,
        value_min = 0,
        value_max = 100,
        value_step = 5,
        value_hold_step = 25,
        unit = "%",
        ok_text = _("Apply"),
        callback = function(spin)
            self.settings.dimming = clampInt(spin.value, 0, 100, self.settings.dimming)
            self:_saveSettings()
            self:_refresh(false)
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    })
end

return ReadingRulerBand
