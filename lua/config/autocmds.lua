-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
--
-- Add any additional autocmds here
-- with `vim.api.nvim_create_autocmd`
--
-- Or remove existing autocmds by their group name (which is prefixed with `lazyvim_` for the defaults)
-- e.g. vim.api.nvim_del_augroup_by_name("lazyvim_wrap_spell")

-- Bloqueia :q
_G.q_block = function()
  local ft = vim.bo.filetype
  if ft == "snacks_explorer" or ft == "snacks_picker_list" then
    return ""
  else
    return "q"
  end
end

-- Bloqueia :bd
_G.bd_block = function()
  local ft = vim.bo.filetype
  if ft == "snacks_explorer" or ft == "snacks_picker_list" then
    return ""
  end
  return "lua Snacks.bufdelete()"
end

vim.cmd([[cnoreabbrev <expr> q v:lua.q_block()]])
vim.cmd([[cnoreabbrev <expr> bd v:lua.bd_block()]])

vim.api.nvim_create_autocmd("WinEnter", {
  callback = function()
    local ft = vim.bo.filetype
    if ft == "snacks_explorer" or ft == "snacks_picker_list" then
      vim.keymap.set("n", "q", "<nop>", { buffer = true, silent = true })
      vim.keymap.set("n", "<Esc>", "<nop>", { buffer = true, silent = true })
      vim.keymap.set("n", "<leader>bd", "<nop>", { buffer = true, silent = true })
      vim.keymap.set("n", "<leader>bD", "<nop>", { buffer = true, silent = true })
    end
  end,
})

-- Cria um keymap para executar sucrase-node em arquivos js e ts
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "javascript", "typescript", "typescriptreact" },
  callback = function()
    vim.keymap.set(
      "n",
      "<localleader>b",
      ':w<CR>:split | term npx sucrase-node "%"; read -p "\\n[Pressione ENTER para fechar]"<CR>i',
      { desc = "Run JS/TS with sucrase-node", buffer = true, silent = true }
    )
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  pattern = { "markdown", "text" },
  callback = function()
    vim.opt_local.spell = false
  end,
})

-- PlantUML
local function render_plantuml(root, file)
  root = vim.fn.fnamemodify(vim.fn.expand(root), ":p"):gsub("/$", "")

  local puml_dir = root .. "/puml"
  local svg_dir = root .. "/svg"

  if vim.fn.isdirectory(puml_dir) == 0 then
    vim.notify("Pasta não encontrada: " .. puml_dir, vim.log.levels.ERROR)
    return
  end

  if not file or vim.fn.filereadable(file) == 0 then
    vim.notify("Arquivo .puml não encontrado.", vim.log.levels.ERROR)
    return
  end

  vim.fn.mkdir(svg_dir, "p")

  local filename = vim.fn.fnamemodify(file, ":t")
  local svg_file = svg_dir .. "/" .. filename:gsub("%.puml$", ".svg")

  vim.system({
    "plantuml",
    "-tsvg",
    "-o",
    svg_dir,
    filename,
  }, {
    cwd = puml_dir,
    text = true,
  }, function(result)
    vim.schedule(function()
      if result.code ~= 0 then
        vim.notify(
          "Erro ao gerar diagrama:\n" .. (result.stderr or "") .. "\n" .. (result.stdout or ""),
          vim.log.levels.ERROR
        )
        return
      end

      vim.notify("Diagrama atualizado: " .. filename, vim.log.levels.INFO)

      vim.system({ "firefox", svg_file }, { detach = true })
    end)
  end)
end

vim.api.nvim_create_user_command("PlantumlPreview", function(opts)
  local root = opts.args ~= "" and opts.args or "docs/create-account"
  local file = vim.api.nvim_buf_get_name(0)

  render_plantuml(root, file)
end, {
  nargs = "?",
  complete = "dir",
})

-- Regenera somente o diagrama editado ao salvar.
vim.api.nvim_create_autocmd("BufWritePost", {
  pattern = "*.puml",
  callback = function()
    local file = vim.api.nvim_buf_get_name(0)
    local puml_dir = vim.fn.fnamemodify(file, ":h")

    if vim.fn.fnamemodify(puml_dir, ":t") == "puml" then
      local root = vim.fn.fnamemodify(puml_dir, ":h")
      render_plantuml(root, file)
    end
  end,
})
