local paths = {}
for _, entry in ipairs({{"/f1k", 70}, {"/f10k", 20}, {"/f100k", 9}, {"/f1m", 1}}) do
    for _ = 1, entry[2] do paths[#paths + 1] = entry[1] end
end
math.randomseed(1)
for i = #paths, 2, -1 do
    local j = math.random(i)
    paths[i], paths[j] = paths[j], paths[i]
end
local n = 0
request = function()
    n = n % #paths + 1
    return wrk.format(nil, paths[n])
end
