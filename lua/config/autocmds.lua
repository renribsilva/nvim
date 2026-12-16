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
local function find_puml_root(filepath)
  local current = vim.fn.fnamemodify(filepath, ":p:h")
  while current and current ~= "/" and current ~= "." do
    if vim.fn.fnamemodify(current, ":t") == "puml" then
      return vim.fn.fnamemodify(current, ":h"), current
    end
    local parent = vim.fn.fnamemodify(current, ":h")
    if parent == current then
      break
    end
    current = parent
  end
  return nil, nil
end

local function render_plantuml(root, file)
  file = vim.fn.fnamemodify(vim.fn.expand(file), ":p")

  if not root or root == "" then
    root = find_puml_root(file) or "docs/mediawiki"
  end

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

  -- Garante que o arquivo está dentro de puml_dir e obtém o caminho relativo (ex: subpasta/arq.puml)
  local puml_prefix = puml_dir .. "/"
  local rel_file
  if file:sub(1, #puml_prefix) == puml_prefix then
    rel_file = file:sub(#puml_prefix + 1)
  else
    rel_file = vim.fn.fnamemodify(file, ":t")
  end

  local rel_svg = rel_file:gsub("%.puml$", ".svg")
  local svg_file = svg_dir .. "/" .. rel_svg
  local svg_target_dir = vim.fn.fnamemodify(svg_file, ":h")

  vim.fn.mkdir(svg_target_dir, "p")

  vim.system({
    "plantuml",
    "-tsvg",
    "-o",
    svg_target_dir,
    rel_file,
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

      vim.notify("Diagrama atualizado: " .. rel_file, vim.log.levels.INFO)

      vim.system({ "firefox", svg_file }, { detach = true })
    end)
  end)
end

vim.api.nvim_create_user_command("PlantumlPreview", function(opts)
  local file = vim.api.nvim_buf_get_name(0)
  local root = opts.args ~= "" and opts.args or nil

  render_plantuml(root, file)
end, {
  nargs = "?",
  complete = "dir",
})

-- Regenera somente o diagrama editado ao salvar (suporta subpastas dentro de puml/).
vim.api.nvim_create_autocmd("BufWritePost", {
  pattern = "*.puml",
  callback = function()
    local file = vim.api.nvim_buf_get_name(0)
    local root = find_puml_root(file)

    if root then
      render_plantuml(root, file)
    end
  end,
})

-- Clipboard remoto via túnel SSH
vim.api.nvim_create_autocmd("TextYankPost", {
  callback = function()
    local contents = vim.v.event.regcontents

    if not contents then
      return
    end

    local lines

    if type(contents) == "string" then
      lines = { contents }
    else
      lines = contents
    end

    local text = table.concat(lines, "\n")

    if vim.v.event.regtype == "V" then
      text = text .. "\n"
    end

    local job = vim.fn.jobstart({
      "nc",
      "-N",
      "127.0.0.1",
      "8765",
    }, {
      stdin = "pipe",
    })

    if job <= 0 then
      return
    end

    vim.fn.chansend(job, text)
    vim.fn.chanclose(job, "stdin")
  end,
})

-- Colagem do clipboard local via túnel SSH
local function paste_remote_clipboard(before)
  local text = vim.fn.system({
    "nc",
    "-N",
    "127.0.0.1",
    "8766",
  })

  if vim.v.shell_error ~= 0 then
    vim.notify("Não foi possível acessar o clipboard local", vim.log.levels.ERROR)
    return
  end

  if text == "" then
    return
  end

  vim.fn.setreg('"', text, "v")

  local count = vim.v.count1
  vim.cmd.normal({ args = { tostring(count) .. (before and "P" or "p") }, bang = true })
end

vim.keymap.set("n", "p", function()
  paste_remote_clipboard(false)
end, { desc = "Colar do clipboard local" })

vim.keymap.set("n", "P", function()
  paste_remote_clipboard(true)
end, { desc = "Colar do clipboard local antes" })
