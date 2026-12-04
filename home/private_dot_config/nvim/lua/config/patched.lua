return function(module, edits)
  local path = vim.api.nvim_get_runtime_file("lua/" .. module:gsub("%.", "/") .. ".lua", false)[1]
  assert(path, "Missing plugin module: " .. module)
  local file = assert(io.open(path, "r"))
  local source = file:read("*a")
  file:close()

  for _, edit in ipairs(edits) do
    local first, last = source:find(edit[1], 1, true)
    assert(
      first and not source:find(edit[1], last + 1, true),
      "Review the local patch for " .. module .. " after updating it"
    )
    source = source:sub(1, first - 1) .. edit[2] .. source:sub(last + 1)
  end

  local result = assert(loadstring(source, "@" .. path))(module, path)
  package.loaded[module] = result
  return result
end
