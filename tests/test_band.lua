-- Run from the plugin folder: lua tests/test_band.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local Band = require("lib.band")

local function box(x, y, w, h) return { x = x, y = y, w = w, h = h } end
local function eq(actual, expected, label)
    assert(actual == expected, string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
end

-- Header and footer are outside the body; same-line fragments and a short
-- paragraph ending each count as one line.
local layout = Band.buildLayout({
    box(0, 5, 100, 15),     -- header (centre 12.5)
    box(10, 40, 80, 14),    -- line 1
    box(95, 42, 50, 12),    -- line 1, second fragment
    box(10, 62, 40, 10),    -- line 2, short
    box(10, 78, 120, 16),   -- line 3
    box(10, 110, 100, 24),  -- line 4, taller heading
    box(10, 148, 70, 12),   -- line 5
    box(10, 163, 60, 6),    -- line 6
    box(10, 174, 100, 10),  -- footer (centre 179)
}, 30, 170)

eq(#layout.lines, 6, "line count")
local expected_edges = { 40, 58, 75, 102, 141, 161, 169 }
for i, edge in ipairs(expected_edges) do
    eq(layout.edges[i], edge, "edge " .. i)
end

eq(Band.lastFullStart(layout, 3), 4, "last full 3-line band start")
local top, bottom, first, last = Band.bounds(layout, 1, 3)
eq(top, 40, "band top"); eq(bottom, 102, "band bottom")
eq(first, 1, "first line"); eq(last, 3, "last line")
local areas = Band.dimAreas(layout, 1, 3)
eq(#areas, 2, "dim area count")
eq(areas[1].top, 30, "header stays clear"); eq(areas[1].bottom, 40, "top dim ends at band")
eq(areas[2].top, 102, "bottom dim starts after band"); eq(areas[2].bottom, 170, "footer stays clear")

-- Near the bottom the band shrinks to just the remaining lines.
top, bottom, first, last = Band.bounds(layout, 5, 3)
eq(first, 5, "partial band first line"); eq(last, 6, "partial band last line")
eq(top, 141, "partial band top"); eq(bottom, 169, "partial band bottom")
local tail_areas = Band.dimAreas(layout, 5, 3)
eq(tail_areas[2].top, 169, "dimmed area resumes after the short band")
eq(tail_areas[2].bottom, 170, "footer stays clear below a short band")

-- A start past the page clamps to the final line.
local clamped_areas = Band.dimAreas(layout, 99, 3)
eq(#clamped_areas, 2, "clamped bottom areas")
eq(clamped_areas[2].top, 169, "clamped band bottom"); eq(clamped_areas[2].bottom, 170, "footer clear at bottom")

-- Whole-band and one-line steps, including the page edges.
eq(Band.move(layout, 1, 3, 1, 3), 4, "whole-band step down")
eq(Band.move(layout, 4, 3, 1, 3), nil, "next page at bottom")
local _, next_dir = Band.move(layout, 4, 3, 1, 3)
eq(next_dir, "next", "next page direction")
eq(Band.move(layout, 2, 3, -1, 3), 1, "overshoot backward stops at first band")
eq(Band.move(layout, 1, 3, -1, 3), nil, "prev page at top")
local _, prev_dir = Band.move(layout, 1, 3, -1, 3)
eq(prev_dir, "prev", "prev page direction")
eq(Band.move(layout, 1, 3, 1, 1), 2, "one-line step down")
eq(Band.move(layout, 4, 3, 1, 1), 5, "one-line step enters short tail band")
eq(Band.move(layout, 5, 3, 1, 1), 6, "one-line step to final line")
eq(Band.move(layout, 6, 3, 1, 1), nil, "one-line next page after final line")
eq(Band.move(layout, 4, 3, -1, 1), 3, "one-line step up")

local function layoutOf(count)
    local boxes = {}
    for i = 1, count do boxes[#boxes + 1] = box(10, 40 + i * 20, 60, 14) end
    return Band.buildLayout(boxes, 0, 500)
end
local function forward(layout, rows)
    local seq, pos = {}, 1
    while true do
        seq[#seq + 1] = pos
        local nxt = Band.move(layout, pos, rows, 1, rows)
        if not nxt then return table.concat(seq, ",") end
        pos = nxt
    end
end
local function backward(layout, rows)
    local seq, pos = {}, Band.lastFullStart(layout, rows)
    while true do
        seq[#seq + 1] = pos
        local prv = Band.move(layout, pos, rows, -1, rows)
        if not prv then return table.concat(seq, ",") end
        pos = prv
    end
end

-- 10 lines, 3-line band: 1-3, 4-6, 7-9, then the shortened 10-10 band.
local ten = layoutOf(10)
eq(forward(ten, 3), "1,4,7,10", "whole-band forward sequence with short tail")
eq(backward(ten, 3), "8,5,2,1", "whole-band reverse sequence")
eq(Band.lastFullStart(ten, 3), 8, "backward arrival uses last full band")
local _, _, pfirst, plast = Band.bounds(ten, 10, 3)
eq(pfirst, 10, "10-line tail starts at 10"); eq(plast, 10, "10-line tail ends at 10")

-- 11 lines, 4-line band: 1-4, 5-8, then the shortened 9-11 band.
local eleven = layoutOf(11)
eq(forward(eleven, 4), "1,5,9", "4-line band on 11 lines")
_, _, pfirst, plast = Band.bounds(eleven, 9, 4)
eq(pfirst, 9, "11-line tail starts at 9"); eq(plast, 11, "11-line tail ends at 11")

-- 12 lines, 4-line band: exactly three full bands.
eq(forward(layoutOf(12), 4), "1,5,9", "4-line band on 12 lines")

-- Superscripts belong to their main line; the next line is separate.
local sup = Band.buildLayout({ box(10, 70, 60, 14), box(72, 66, 8, 5), box(10, 92, 60, 14) }, 0, 200)
eq(#sup.lines, 2, "superscript line count")
eq(sup.edges[1], 66, "superscript band top")

-- Tightly spaced full lines that overlap by a pixel stay two lines.
local tight = Band.buildLayout({ box(10, 40, 60, 14), box(10, 53, 60, 14) }, 0, 200)
eq(#tight.lines, 2, "tight line spacing stays separate")

-- Dimming stops above the footer even though lines and the band may extend lower.
local clipped = {
    lines = layout.lines, edges = layout.edges,
    body_top = 30, body_bottom = 170, dim_top = 30, dim_bottom = 96,
}
local clipped_areas = Band.dimAreas(clipped, 5, 3)
eq(#clipped_areas, 1, "only the area above the footer is dimmed")
eq(clipped_areas[1].top, 30, "clipped dim starts under header")
eq(clipped_areas[1].bottom, 96, "clipped dim stops at footer top")

-- A page with no more lines than the band has nothing to dim.
local short = Band.buildLayout({ box(10, 40, 60, 14), box(10, 62, 60, 14) }, 30, 170)
eq(#Band.dimAreas(short, 1, 3), 0, "short page undimmed")
eq(#Band.dimAreas(Band.buildLayout({}, 30, 170), 1, 3), 0, "empty page undimmed")

-- Boxes whose centre is on or past the body edges are header/footer.
local edges = Band.buildLayout({ box(0, 20, 20, 20), box(0, 165, 20, 10) }, 30, 170)
eq(#edges.lines, 1, "boundary boxes filtered")

print("band tests passed")
