-- Pure geometry for the reading band. No KOReader dependencies.

local Band = {}

local function clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

local function sameLine(group, box)
    local overlap = math.min(group.bottom, box.bottom) - math.max(group.top, box.top)
    if overlap <= 0 then return false end
    local group_h = group.bottom - group.top
    local box_h = box.bottom - box.top
    if overlap >= 0.5 * math.min(group_h, box_h) then return true end
    -- A superscript/ruby box may only clip its main line slightly. Its centre
    -- is still close to the line's centre, unlike two tightly spaced full lines.
    local group_center = (group.top + group.bottom) / 2
    local box_center = (box.top + box.bottom) / 2
    return math.abs(group_center - box_center) <= 0.75 * math.max(group_h, box_h)
end

-- Turn word/segment boxes into visual rows of text, ignoring anything whose
-- centre is in the page header or footer.
function Band.buildLayout(boxes, body_top, body_bottom)
    local filtered = {}
    for _, box in ipairs(boxes or {}) do
        local x, y, w, h = tonumber(box.x), tonumber(box.y), tonumber(box.w), tonumber(box.h)
        if x and y and w and h and w > 0 and h > 0 then
            local center = y + h / 2
            if center >= body_top and center < body_bottom then
                filtered[#filtered + 1] = {
                    x = x, w = w, top = y, bottom = y + h,
                }
            end
        end
    end
    table.sort(filtered, function(a, b)
        if a.top == b.top then return a.x < b.x end
        return a.top < b.top
    end)

    local lines = {}
    for _, box in ipairs(filtered) do
        local target, best_overlap
        for _, line in ipairs(lines) do
            if sameLine(line, box) then
                local overlap = math.min(line.bottom, box.bottom) - math.max(line.top, box.top)
                if not best_overlap or overlap > best_overlap then
                    target, best_overlap = line, overlap
                end
            end
        end
        if target then
            target.top = math.min(target.top, box.top)
            target.bottom = math.max(target.bottom, box.bottom)
        else
            lines[#lines + 1] = { top = box.top, bottom = box.bottom }
        end
    end
    table.sort(lines, function(a, b)
        if a.top == b.top then return a.bottom < b.bottom end
        return a.top < b.top
    end)

    -- edges[i] .. edges[i + 1] is the full line cell, including half of the
    -- leading above and below it.
    local edges = {}
    local count = #lines
    if count == 0 then
        edges[1] = body_top
        edges[2] = body_bottom
    else
        edges[1] = clamp(math.floor(lines[1].top), body_top, body_bottom)
        for i = 2, count do
            local boundary = math.floor((lines[i - 1].bottom + lines[i].top) / 2)
            edges[i] = clamp(boundary, edges[i - 1], body_bottom)
        end
        edges[count + 1] = clamp(math.ceil(lines[count].bottom), edges[count], body_bottom)
    end

    return {
        lines = lines,
        edges = edges,
        body_top = body_top,
        body_bottom = body_bottom,
    }
end

-- Start of the band that ends exactly on the page's last line.
function Band.lastFullStart(layout, rows)
    local count = #layout.lines
    if count == 0 then return 1 end
    return math.max(1, count - rows + 1)
end

function Band.clampStart(layout, start)
    local count = #layout.lines
    if count == 0 then return 1 end
    return clamp(start or 1, 1, count)
end

-- Top and bottom of the clear band, plus the indexes of its first and last line.
-- Near the bottom the band shrinks to cover only the lines that remain.
function Band.bounds(layout, start, rows)
    local count = #layout.lines
    if count == 0 then return nil end
    start = Band.clampStart(layout, start)
    local last = math.min(start + rows - 1, count)
    return layout.edges[start], layout.edges[last + 1], start, last
end

-- Areas to dim. A page with no more than `rows` lines has nothing to dim.
-- Dimming is clipped to dim_top..dim_bottom (below the header, above the
-- footer), while lines are detected across the whole page.
function Band.dimAreas(layout, start, rows)
    local areas = {}
    local count = #layout.lines
    if count == 0 or count <= rows then return areas end
    local dim_top = layout.dim_top or layout.body_top
    local dim_bottom = layout.dim_bottom or layout.body_bottom
    if dim_bottom <= dim_top then return areas end
    local top, bottom = Band.bounds(layout, start, rows)
    if top > dim_top then
        local area_bottom = math.min(top, dim_bottom)
        if area_bottom > dim_top then
            areas[#areas + 1] = { top = dim_top, bottom = area_bottom }
        end
    end
    if bottom < dim_bottom then
        local area_top = math.max(bottom, dim_top)
        if dim_bottom > area_top then
            areas[#areas + 1] = { top = area_top, bottom = dim_bottom }
        end
    end
    return areas
end

-- Move a whole band (step = rows) or one line (step = 1).
-- Moving down may start a shorter band on the last lines of the page; the next
-- press then needs "next". Moving up clamps on the first band; the next press
-- from there needs "prev".
function Band.move(layout, start, rows, direction, step)
    local count = #layout.lines
    if count == 0 then return nil, direction > 0 and "next" or "prev" end
    start = Band.clampStart(layout, start)
    if direction > 0 then
        local candidate = start + step
        if candidate > count then return nil, "next" end
        return candidate
    end
    if start <= 1 then return nil, "prev" end
    return math.max(start - step, 1)
end

return Band
