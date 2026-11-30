-- Keep LazyVim's lang.dotnet extra (treesitter, csharpier, netcoredbg, neotest)
-- but use Roslyn instead of OmniSharp.
-- the Mason-installed roslyn-language-server apphost and nvim-lspconfig's version probe need the Homebrew runtime
vim.env.DOTNET_ROOT = vim.env.DOTNET_ROOT or "/opt/homebrew/opt/dotnet@10/libexec"

return {
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        omnisharp = { enabled = false },
        roslyn_ls = {
          -- Roslyn watches files itself; Neovim's watcher logs ENOENT on a missing path
          capabilities = { workspace = { didChangeWatchedFiles = { dynamicRegistration = false } } },
        },
      },
    },
  },
  {
    "mason-org/mason.nvim",
    opts = { ensure_installed = { "roslyn-language-server" } },
  },
}
