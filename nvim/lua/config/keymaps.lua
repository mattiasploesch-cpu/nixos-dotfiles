-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

-- <leader>cb builds the current project, <leader>cB refreshes the
-- compile_commands.json used by clangd. Supports Meson, CMake/Ninja and Make.
require("config.build").setup()
