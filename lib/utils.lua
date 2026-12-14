local module = {}

function module.deepcopy(value, seen)
    if type(value) ~= "table" then
        return value
    end

    if seen and seen[value] then
        return seen[value]
    end

    local copy = {}
    seen = seen or {}
    seen[value] = copy

    for k, v in pairs(value) do
        copy[module.deepcopy(k, seen)] = module.deepcopy(v, seen)
    end

    return copy
end

function module.shallowcopy(tbl)
    local output = {}
    for k, v in pairs(tbl) do
        output[k] = v
    end
    return output
end

function module.contains(table, element)
    for k, v in pairs(table) do
        if element == v then
            return true
        end
    end
    return false
end

return module
