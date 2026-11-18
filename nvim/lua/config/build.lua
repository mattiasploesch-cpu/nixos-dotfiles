-- Build integration for Meson, CMake/Ninja and plain Make projects.
--
-- Besides starting the build, this keeps a compile_commands.json in the
-- project root. clangd then knows the real compiler flags and include paths in
-- every project, no matter which build directory the build system uses.

local M = {}

local function is_file(path)
  return vim.fn.filereadable(path) == 1
end

local function is_dir(path)
  return vim.fn.isdirectory(path) == 1
end

local root_markers = {
  "meson.build",
  "CMakeLists.txt",
  "build.ninja",
  "GNUmakefile",
  "Makefile",
  "makefile",
}

local function project_root()
  -- Prefer the repository root (LazyVim detects .git and LSP roots). Sub
  -- projects like LibMatti/library also contain a CMakeLists.txt, but only the
  -- top-level one has a configured build directory.
  local root = LazyVim.root()
  if root and root ~= "" and M.kind(root) then
    return root
  end

  local found = vim.fs.root(0, root_markers)
  if found then
    return found
  end

  if root and root ~= "" then
    return root
  end
  return vim.uv.cwd()
end

local function first_dir(base, names, marker)
  for _, name in ipairs(names) do
    local dir = base .. "/" .. name
    if is_dir(dir) and (is_dir(dir .. "/" .. marker) or is_file(dir .. "/" .. marker)) then
      return name
    end
  end
end

---Detect the build system of the current project.
---@param base string
---@return "meson"|"cmake"|"ninja"|"make"|nil
function M.kind(base)
  if is_file(base .. "/meson.build") then
    return "meson"
  end
  if is_file(base .. "/CMakeLists.txt") then
    return "cmake"
  end
  if is_file(base .. "/build.ninja") then
    return "ninja"
  end
  if is_file(base .. "/GNUmakefile") or is_file(base .. "/Makefile") or is_file(base .. "/makefile") then
    return "make"
  end
end

local function meson_dir(base)
  return first_dir(base, { "build", "builddir", "_build" }, "meson-private") or "build"
end

local function cmake_dir(base)
  return first_dir(base, { "build", "builddir", "_build", "out" }, "CMakeCache.txt") or "build"
end

local function ninja_dir(base)
  if is_file(base .. "/build.ninja") then
    return "."
  end
  return first_dir(base, { "build", "builddir", "_build", "out" }, "build.ninja") or "build"
end

local function build_command(base, kind)
  if kind == "meson" then
    local dir = meson_dir(base)
    if not is_dir(base .. "/" .. dir .. "/meson-private") then
      local setup = "meson setup " .. vim.fn.shellescape(dir)
      return { "sh", "-c", setup .. " && meson compile -C " .. vim.fn.shellescape(dir) }
    end
    return { "meson", "compile", "-C", dir }
  elseif kind == "cmake" then
    local dir = cmake_dir(base)
    if not is_file(base .. "/" .. dir .. "/CMakeCache.txt") then
      local configure = "cmake -S . -B " .. vim.fn.shellescape(dir) .. " -DCMAKE_EXPORT_COMPILE_COMMANDS=ON"
      return { "sh", "-c", configure .. " && cmake --build " .. vim.fn.shellescape(dir) .. " -j" }
    end
    return { "cmake", "--build", dir, "-j" }
  elseif kind == "ninja" then
    return { "ninja", "-C", ninja_dir(base) }
  elseif kind == "make" then
    return { "make", "-j" }
  end
end

local function compdb_command(base, kind)
  if kind == "meson" then
    local dir = meson_dir(base)
    if is_dir(base .. "/" .. dir .. "/meson-private") then
      return { "meson", "setup", "--reconfigure", dir }, dir
    end
    return { "meson", "setup", dir }, dir
  elseif kind == "cmake" then
    local dir = cmake_dir(base)
    return { "cmake", "-S", ".", "-B", dir, "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }, dir
  elseif kind == "ninja" then
    local dir = ninja_dir(base)
    local cmd = "ninja -C " .. vim.fn.shellescape(dir) .. " -t compdb > compile_commands.json"
    return { "sh", "-c", cmd }, nil
  elseif kind == "make" then
    if vim.fn.executable("bear") == 1 then
      return { "bear", "--", "make" }, nil
    end
    vim.notify("Make needs 'bear' for compile_commands.json (pkgs.bear).", vim.log.levels.WARN)
  end
end

---Expose <builddir>/compile_commands.json in the project root.
local function link_compdb(base, dir)
  if not dir or dir == "." then
    return
  end
  local src = base .. "/" .. dir .. "/compile_commands.json"
  if not is_file(src) then
    return
  end

  local dst = base .. "/compile_commands.json"
  local target = dir .. "/compile_commands.json"
  local stat = vim.uv.fs_lstat(dst)
  if stat then
    if stat.type == "link" and vim.uv.fs_readlink(dst) == target then
      return
    end
    -- Keep a stale, regular compile_commands.json around instead of losing it.
    vim.uv.fs_rename(dst, dst .. ".bak")
  end

  local ok, err = vim.uv.fs_symlink(target, dst)
  if not ok then
    vim.notify("Could not link compile_commands.json: " .. tostring(err), vim.log.levels.WARN)
  end
end

function M.build()
  local base = project_root()
  local kind = M.kind(base)
  if not kind then
    vim.notify("No Meson, CMake, Ninja or Make project found.", vim.log.levels.WARN)
    return
  end

  Snacks.terminal.open(build_command(base, kind), { cwd = base, auto_close = false, interactive = false })
end

function M.compdb()
  local base = project_root()
  local kind = M.kind(base)
  if not kind then
    vim.notify("No Meson, CMake, Ninja or Make project found.", vim.log.levels.WARN)
    return
  end

  local cmd, dir = compdb_command(base, kind)
  if not cmd then
    return
  end

  vim.system(cmd, { cwd = base }, function(obj)
    vim.schedule(function()
      if obj.code ~= 0 then
        vim.notify(
          ("compile_commands.json failed (%s): %s"):format(kind, (obj.stderr or ""):gsub("%s+$", "")),
          vim.log.levels.ERROR
        )
        return
      end
      link_compdb(base, dir)
      vim.notify("compile_commands.json updated (" .. kind .. ").", vim.log.levels.INFO)
    end)
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("Build", M.build, { desc = "Build the current project" })
  vim.api.nvim_create_user_command("CompileDb", M.compdb, { desc = "Generate compile_commands.json for clangd" })

  vim.keymap.set("n", "<leader>cb", M.build, { desc = "Build project" })
  vim.keymap.set("n", "<leader>cB", M.compdb, { desc = "Compile commands (clangd)" })
end

return M
