#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCK="$ROOT/home/private_dot_config/nvim/nvim-pack-lock.json"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/${NVIM_APPNAME:-nvim}"
DEPLOYED_LOCK="$CONFIG/nvim-pack-lock.json"

# Refuse existing drift; only restore lockfile changes made by a failed download.
if [ ! -f "$LOCK" ] || [ ! -f "$DEPLOYED_LOCK" ] || [ "$(<"$LOCK")" != "$(<"$DEPLOYED_LOCK")" ]; then
  echo "Neovim plugin setup: apply the repository lockfile first." >&2
  exit 1
fi
export GIT_TERMINAL_PROMPT=0
for attempt in 1 2 3; do
  echo "==> Installing locked Neovim plugins (attempt $attempt/3)"
  if nvim --headless -u NONE -i NONE -l /dev/stdin "$ROOT" <<'LUA'
local root = arg[1]
local config = vim.fn.stdpath("config")
local pack_root = vim.fn.stdpath("data") .. "/site/pack/core"
local pack_dir = pack_root .. "/opt"
local lock = vim.json.decode(table.concat(vim.fn.readfile(root .. "/home/private_dot_config/nvim/nvim-pack-lock.json"), "\n"))
local failures = {}
local function fail(message)
  failures[#failures + 1] = message
end
local function git(dir, ...)
  local command = { "git", "-C", dir }
  vim.list_extend(command, { ... })
  local result = vim.system(command, { text = true }):wait(120000)
  if result.code ~= 0 then
    io.stderr:write(result.stderr or "", "\n")
    return nil
  end
  return vim.trim(result.stdout)
end

local ok, err = pcall(function()
  -- Check declarations without triggering vim.pack's batch downloader.
  local add, specs, names = vim.pack.add, {}, {}
  vim.pack.add = function(entries)
    for _, entry in ipairs(entries) do
      if type(entry) == "string" then entry = { src = entry } end
      local name = entry.name or vim.fs.basename(entry.src):gsub("%.git$", "")
      assert(not specs[name], "duplicate plugin: " .. name)
      specs[name] = entry
      names[#names + 1] = name
    end
  end
  dofile(config .. "/lua/config/pack.lua")
  vim.pack.add = add
  assert(vim.tbl_count(specs) == vim.tbl_count(lock.plugins), "plugin declarations differ from the lockfile")
  for name, plugin in pairs(lock.plugins) do
    assert(specs[name].src == plugin.src, "plugin source differs from the lockfile: " .. name)
  end
  -- Preserve empty interrupted clones; never replace existing plugin files.
  for _, name in ipairs(names) do
    local dir = pack_dir .. "/" .. name
    if vim.fn.isdirectory(dir .. "/.git") == 1
      and not vim.uv.fs_stat(dir .. "/.git/index")
      and vim.deep_equal(vim.fn.readdir(dir), { ".git" }) then
      local backup = pack_root .. "/interrupted/" .. name .. "-" .. vim.fn.getpid()
      vim.fn.mkdir(vim.fs.dirname(backup), "p")
      assert(vim.fn.rename(dir, backup) == 0, "cannot preserve interrupted clone: " .. name)
      print("Preserved interrupted clone " .. name .. " at " .. backup)
    end
  end
  -- Fetch one locked commit at a time; vim.pack installs the whole lockfile in one batch.
  for _, name in ipairs(names) do
    print("Provisioning " .. name)
    local dir = pack_dir .. "/" .. name
    if vim.fn.isdirectory(dir) == 0 then
      local staging = pack_root .. "/downloads/" .. name .. "-" .. vim.fn.getpid()
      vim.fn.mkdir(staging, "p")
      assert(git(staging, "init", "--quiet"), "cannot initialize plugin: " .. name)
      assert(git(staging, "remote", "add", "origin", lock.plugins[name].src), "cannot set plugin source: " .. name)
      assert(git(staging, "fetch", "--quiet", "--depth=1", "origin", lock.plugins[name].rev), "cannot fetch locked plugin: " .. name)
      assert(git(staging, "checkout", "--quiet", "--detach", lock.plugins[name].rev), "cannot check out locked plugin: " .. name)
      vim.fn.mkdir(pack_dir, "p")
      assert(vim.fn.rename(staging, dir) == 0, "cannot install plugin: " .. name)
    end
  end
end)
if not ok then fail("Plugin download failed: " .. tostring(err)) end

for name, plugin in pairs(lock.plugins) do
  local dir = pack_dir .. "/" .. name
  if git(dir, "rev-parse", "HEAD") ~= plugin.rev then
    fail(name .. ": missing checkout or revision does not match " .. plugin.rev)
  end
  if git(dir, "remote", "get-url", "origin") ~= plugin.src then
    fail(name .. ": source does not match " .. plugin.src)
  end
  if git(dir, "status", "--porcelain", "--untracked-files=no") ~= "" then
    fail(name .. ": checkout has missing or changed tracked files")
  end
end
for _, name in ipairs(vim.fn.isdirectory(pack_dir) == 1 and vim.fn.readdir(pack_dir) or {}) do
  if not lock.plugins[name] then fail("Unexpected plugin checkout: " .. name) end
end
local deployed = vim.json.decode(table.concat(vim.fn.readfile(config .. "/nvim-pack-lock.json"), "\n"))
if not vim.deep_equal(lock, deployed) then fail("Plugin setup changed the lockfile") end
if #failures > 0 then
  io.stderr:write(table.concat(failures, "\n"), "\n")
  os.exit(1)
end
print("All " .. vim.tbl_count(lock.plugins) .. " plugins match the repository lockfile")
LUA
  then
    exit 0
  fi
  cp "$LOCK" "$DEPLOYED_LOCK"
  echo "Neovim plugin setup failed on attempt $attempt/3." >&2
done
echo "Neovim plugin setup failed after 3 attempts. Regression tests will not run." >&2
exit 1
