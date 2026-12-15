-- Run without a Rex server on the configuration that chezmoi installed.
local bindings, modes = {}, {}
rex = {
  bind = function(key, action, args)
    assert(not bindings[key], "Duplicate Rex binding: " .. key)
    bindings[key] = { action, args }
  end,
  mode = function(name, options)
    assert(not modes[name], "Duplicate Rex mode: " .. name)
    modes[name] = options
  end,
}
dofile(arg[1])

local function expect(key, action, args)
  local expected = { action, args }
  assert(vim.deep_equal(bindings[key], expected),
    ("Rex binding %s: expected %s, got %s"):format(key, vim.inspect(expected), vim.inspect(bindings[key])))
end

expect("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })
expect("ctrl+b>x", "pane.close")
expect("ctrl+b>shift+x", "client.tab.close")
expect("ctrl+b>shift+\\", "pane.split", { direction = "right" })
expect("ctrl+b>shift+5", "pane.split", { direction = "right" })
expect("ctrl+b>-", "pane.split", { direction = "down" })
expect("ctrl+b>shift+'", "pane.split", { direction = "down" })

assert(modes["repeat"] and modes["repeat"].exclusive == true, "Rex resize mode must be exclusive")
expect("ctrl+b>r", "client.mode.enter", { name = "repeat" })
expect("repeat/enter", "client.mode.exit")
expect("repeat/escape", "client.mode.exit")
for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  expect("ctrl+b>" .. key, "pane.focus", { direction = direction })
  expect("ctrl+b>" .. direction, "pane.focus", { direction = direction })
  expect("ctrl+b>shift+" .. key, "pane.resize", { direction = direction, amount = 5 })
  expect("repeat/shift+" .. key, "pane.resize", { direction = direction, amount = 5 })
end
for index = 1, 9 do
  expect("ctrl+b>" .. index, "client.tab.goto", { index = index })
end
