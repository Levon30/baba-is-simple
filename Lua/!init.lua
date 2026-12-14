local path = "./Data/Worlds/" .. generaldata.strings[WORLD] .. "/lib/?.lua"

if not package.path:find(path, 1, true) then
    package.path = package.path .. ";" .. path
end
