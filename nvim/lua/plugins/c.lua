-- C/C++ language support: Meson LSP, Meson treesitter parser and the
-- clang-tidy based linter for C and C++.
return {
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        mesonlsp = {},
      },
    },
  },
  {
    "nvim-treesitter/nvim-treesitter",
    opts = { ensure_installed = { "make", "meson", "ninja" } },
  },
  {
    "mfussenegger/nvim-lint",
    opts = {
      linters_by_ft = {
        c = { "clangtidy" },
        cpp = { "clangtidy" },
      },
    },
  },
}
