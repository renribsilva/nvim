# Clipboard do Neovim via SSH

## 1. Objetivo

Permitir que textos copiados com `y` no Neovim (LazyVim) executado em um servidor remoto sejam enviados diretamente ao clipboard do notebook local.

O conteúdo copiado deve ficar disponível para:

- Colar em aplicativos do Ubuntu com `Ctrl + Shift + V`.
- Colar no Neovim local com `p`.
- Colar em qualquer outro aplicativo que utilize o clipboard do sistema.

A solução deve preservar o ambiente atual, sem exigir a troca do terminal Ptyxis ou a utilização do tmux.

## 2. Ambiente

### Notebook (máquina local)

- Sistema operacional: Ubuntu.
- Sessão gráfica: Wayland.
- Terminal: Ptyxis.
- Editor: Neovim com LazyVim.
- Clipboard: `wl-copy`.
- Comunicação: OpenBSD Netcat (`nc`).

Dependências verificadas:

```bash
command -v wl-copy
command -v nc
```

Resultados:

```text
/usr/bin/wl-copy
/usr/bin/nc
```

### Servidor remoto

- Acesso via SSH.
- Editor: Neovim com LazyVim.
- Usuário: `renato`.
- Host: `servidor`.

Conexão habitual:

```bash
ssh renato@servidor
```

## 3. Arquitetura

A solução utiliza encaminhamento reverso de portas SSH (`RemoteForward`) para transportar o conteúdo copiado no servidor até o notebook.

Fluxo:

```text
NOTEBOOK (Ubuntu / Wayland)
│
├── Ptyxis
│
├── Receptor Netcat
│   └── nc -l 127.0.0.1 8765
│
├── wl-copy
│   └── Clipboard do Ubuntu
│
└── SSH
    │
    │ RemoteForward 8765
    │
    ▼
SERVIDOR REMOTO
│
├── SSH
│
├── Neovim / LazyVim
│
└── TextYankPost
    │
    └── nc 127.0.0.1 8765
        │
        └── Envia o conteúdo copiado
```

O SSH transporta os dados pelo túnel criptografado. O `wl-copy` recebe o conteúdo no notebook e atualiza o clipboard do Wayland.

## 4. Configuração do notebook

### 4.1. Criar o diretório de scripts

```bash
mkdir -p ~/.local/bin
```

### 4.2. Receptor do clipboard

O notebook precisa manter um processo aguardando conexões do servidor.

Comando utilizado:

```bash
while true; do
    nc -l 127.0.0.1 8765 | wl-copy
done
```

Esse processo:

1. Aguarda uma conexão na porta `8765`.
2. Recebe o conteúdo enviado pelo servidor.
3. Encaminha os dados para `wl-copy`.
4. Aguarda a próxima conexão.

O receptor deve permanecer ativo durante a sessão SSH.

# 5. Configuração SSH

O encaminhamento reverso de portas precisa ser configurado na máquina local (notebook), pois é ela que inicia a conexão SSH com o servidor.

Para evitar informar manualmente os parâmetros do túnel a cada conexão, utilizamos o arquivo de configuração do OpenSSH:

```text
~/.ssh/config
```

### 5.1. Configurar o arquivo SSH

No notebook, abrir:

```bash
nvim ~/.ssh/config
```

Adicionar o seguinte bloco:

```sshconfig
Host servidor
    HostName 100.80.25.28
    User renato
    RemoteForward 8765 127.0.0.1:8765
```

Descrição das opções:

- `Host servidor`: define o apelido utilizado para identificar a conexão.
- `HostName 100.80.25.28`: informa o endereço Tailscale do servidor remoto.
- `User renato`: define o usuário utilizado na autenticação SSH.
- `RemoteForward 8765 127.0.0.1:8765`: estabelece o encaminhamento reverso da porta `8765` do servidor para a porta `8765` do notebook.

Caso o arquivo já possua um bloco `Host servidor`, basta acrescentar a diretiva `RemoteForward` ao bloco existente, evitando configurações duplicadas.

### 5.2. Utilização

Depois de configurar o arquivo, não será mais necessário informar manualmente o encaminhamento de portas.

A conexão habitual:

```bash
ssh renato@servidor
```

continuará funcionando normalmente, mas agora estabelecerá automaticamente o túnel necessário para o clipboard remoto.

### 5.3. Relação com o receptor local

O `RemoteForward` não inicia o receptor `nc` no notebook.

Portanto, o processo abaixo ainda precisa estar ativo na máquina local:

```bash
while true; do
    nc -l 127.0.0.1 8765 | wl-copy
done
```

A automatização desse processo é tratada separadamente na seção de pendências.

## 6. Configuração do LazyVim no servidor

Arquivo:

```text
~/.config/nvim/lua/config/autocmds.lua
```

Adicionar:

```lua
-- Clipboard remoto via túnel SSH
vim.api.nvim_create_autocmd("TextYankPost", {
  callback = function()
    local contents = vim.v.event.regcontents

    if not contents then
      return
    end

    local lines = type(contents) == "string" and { contents } or contents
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
```

### Funcionamento

O evento `TextYankPost` é executado após uma operação de yank.

O callback:

1. Obtém o conteúdo copiado por meio de `vim.v.event.regcontents`.
2. Normaliza o conteúdo para uma lista de linhas.
3. Preserva a quebra de linha em operações linewise (`V`).
4. Inicia o Netcat.
5. Envia o conteúdo para a porta `8765` do servidor.
6. Fecha a entrada do processo para finalizar o envio.

O SSH transporta esses dados até o notebook.

**Importante:** não é necessário configurar OSC 52 nesse fluxo.

## 7. Configuração do LazyVim no notebook

Arquivo:

```text
~/.config/nvim/lua/config/options.lua
```

Adicionar:

```lua
vim.opt.clipboard = "unnamedplus"
```

Essa configuração permite que o Neovim local utilize o clipboard do sistema operacional.

Como o notebook utiliza Wayland e possui `wl-copy`, o conteúdo recebido do servidor poderá ser utilizado normalmente pelo Neovim local.

## 8. Testes realizados

### Teste 1 — Verificação do clipboard

No notebook:

```bash
echo "$XDG_SESSION_TYPE"
command -v wl-copy
command -v nc
```

Resultado:

```text
wayland
/usr/bin/wl-copy
/usr/bin/nc
```

### Teste 2 — Receptor local

No notebook:

```bash
while true; do
    nc -l 127.0.0.1 8765 | wl-copy
done
```

### Teste 3 — Conexão SSH com encaminhamento

```bash
ssh -R 8765:127.0.0.1:8765 renato@servidor
```

### Teste 4 — Envio de conteúdo

Dentro do servidor:

```bash
printf 'Teste de clipboard SSH' | nc -N 127.0.0.1 8765
```

Resultado observado no notebook:

```text
Teste de clipboard SSH
```

**Conclusão:** o encaminhamento SSH e a integração com `wl-copy` foram testados com sucesso.

## 9. Utilização esperada

Depois de concluída a configuração:

| Operação | Resultado |
|---|---|
| `yy` no Neovim remoto | Copia a linha para o notebook |
| `y` no Neovim remoto | Copia a seleção para o notebook |
| `Ctrl + Shift + V` no Ubuntu | Cola o conteúdo remoto |
| `p` no Neovim local | Cola o conteúdo remoto |

## 10. Limitações e considerações

- O receptor precisa estar ativo no notebook.
- O encaminhamento SSH precisa estar estabelecido.
- O conteúdo é transportado pela conexão SSH criptografada.
- O mecanismo não depende de OSC 52.
- Não é necessário instalar outro terminal.
- Não é necessário utilizar tmux.
- O mecanismo atual envia os yanks realizados no Neovim remoto para o clipboard local, independentemente do registrador utilizado.

## 11. Pendências

1. Criar e testar `~/.ssh/config` com `RemoteForward`.
2. Automatizar a inicialização do receptor no notebook.
3. Garantir que o receptor não seja iniciado em duplicidade.
4. Testar o comportamento com seleções characterwise, linewise e blockwise.
5. Testar yanks de arquivos maiores.
6. Verificar o comportamento quando a conexão SSH é interrompida.
7. Testar a integração completa com `p` no Neovim local.
8. Avaliar tratamento de erros e disponibilidade do receptor.

## 12. Resultado pretendido

Manter o fluxo habitual de trabalho:

```bash
ssh renato@servidor
```

Sem comandos adicionais para iniciar o túnel ou o receptor.

O objetivo final é tornar transparente a comunicação entre o clipboard do Neovim remoto e o clipboard do Ubuntu local.
