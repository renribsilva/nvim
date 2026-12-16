# Clipboard do Neovim via SSH

## 1. Objetivo

Permitir que textos copiados com `y` no Neovim (LazyVim) executado em um servidor remoto sejam enviados diretamente ao clipboard do notebook local.

O conteúdo copiado deve ficar disponível para:

- Colar em aplicativos do Ubuntu com `Ctrl + Shift + V`.
- Colar no Neovim local com `p`.
- Colar em qualquer outro aplicativo que utilize o clipboard do sistema.

A solução preserva o ambiente atual, sem exigir a troca do terminal Ptyxis ou a utilização do tmux.

## 2. Ambiente

### Notebook (máquina local)

- Sistema operacional: Ubuntu.
- Sessão gráfica: Wayland.
- Terminal: Ptyxis.
- Editor: Neovim com LazyVim.
- Clipboard: `wl-copy` e `wl-paste`.
- Comunicação: OpenBSD Netcat (`nc`).
- Gerenciamento dos processos: `systemd --user`.

Dependências:

```bash
command -v wl-copy
command -v wl-paste
command -v nc
```

Resultados:

```text
/usr/bin/wl-copy
/usr/bin/wl-paste
/usr/bin/nc
```

### Servidor remoto

- Acesso via SSH.
- Editor: Neovim com LazyVim.
- Usuário: `renato`.
- Host: `servidor`.
- Endereço Tailscale: `100.80.25.28`.

Conexão habitual:

```bash
ssh renato@servidor
```

## 3. Arquitetura

A solução utiliza encaminhamento reverso de portas SSH (`RemoteForward`) para transportar o conteúdo copiado no servidor até o notebook.

O funcionamento é dividido em dois serviços independentes no notebook:

1. `clipboard-receiver.service`: recebe os dados e atualiza o clipboard do Wayland.
2. `clipboard-tunnel.service`: mantém o túnel SSH aberto e tenta restabelecê-lo automaticamente em caso de falha.

Fluxo:

```text
NOTEBOOK (Ubuntu / Wayland)
│
├── systemd --user
│   │
│   ├── clipboard-receiver.service
│   │   └── nc -l 127.0.0.1 8765
│   │       └── wl-copy
│   │
│   └── clipboard-tunnel.service
│       └── ssh -NT servidor
│           │
│           │ RemoteForward 8765
│           │
│           ▼
│
└──────────────────────────────────────
                 SSH
┌──────────────────────────────────────
│
SERVIDOR REMOTO
│
├── Porta 127.0.0.1:8765
│
└── Neovim / LazyVim
    │
    └── TextYankPost
        │
        └── nc -N 127.0.0.1 8765
            └── Envia o conteúdo copiado
```

O SSH transporta os dados pelo túnel criptografado. O Netcat recebe o conteúdo no notebook e o encaminha para `wl-copy`, que atualiza o clipboard do Wayland.

## 4. Configuração do notebook

### 4.1. Dependências

Verificar a disponibilidade dos programas:

```bash
command -v wl-copy
command -v wl-paste
command -v nc
```

O ambiente utiliza OpenBSD Netcat, que suporta as opções empregadas nesta configuração.

### 4.2. Criar o diretório dos serviços

```bash
mkdir -p ~/.config/systemd/user
```

### 4.3. Criar o serviço receptor

Arquivo:

```text
~/.config/systemd/user/clipboard-receiver.service
```

Conteúdo:

```ini
[Unit]
Description=SSH Remote Clipboard Receiver
After=graphical-session.target

[Service]
Type=simple
ExecStart=/bin/bash -c 'while true; do /usr/bin/nc -l 127.0.0.1 8765 | /usr/bin/wl-copy; done'
Restart=always
RestartSec=1

[Install]
WantedBy=default.target
```

Funcionamento:

1. Aguarda conexões na porta local `8765`.
2. Recebe os dados enviados pelo servidor.
3. Encaminha o conteúdo para `wl-copy`.
4. Aguarda uma nova conexão.
5. Reinicia o processo caso ele seja encerrado inesperadamente.

O Netcat escuta exclusivamente em `127.0.0.1`, não expondo a porta na rede local.

### 4.4. Ativar o receptor

```bash
systemctl --user daemon-reload
systemctl --user enable --now clipboard-receiver.service
```

Verificar:

```bash
systemctl --user status clipboard-receiver.service
```

Estado esperado:

```text
Active: active (running)
```

O serviço é iniciado automaticamente no login do usuário.

## 5. Configuração SSH

O encaminhamento reverso é configurado na máquina local, pois é o notebook que inicia a conexão SSH com o servidor.

Arquivo:

```text
~/.ssh/config
```

Configuração utilizada:

```sshconfig
Host servidor
    HostName 100.80.25.28
    User renato
    RemoteForward 8765 127.0.0.1:8765
```

Descrição:

- `Host servidor`: identifica a conexão pelo apelido.
- `HostName`: endereço Tailscale do servidor.
- `User`: usuário utilizado na autenticação.
- `RemoteForward`: disponibiliza a porta `8765` no servidor e encaminha as conexões para `127.0.0.1:8765` no notebook.

Caso já exista um bloco `Host servidor`, acrescentar as diretivas necessárias ao bloco existente, evitando configurações duplicadas.

### 5.1. Funcionamento do RemoteForward

A diretiva:

```sshconfig
RemoteForward 8765 127.0.0.1:8765
```

estabelece o encaminhamento reverso:

- Porta de escuta: `127.0.0.1:8765` no servidor.
- Destino: `127.0.0.1:8765` no notebook.

O receptor local precisa estar ativo antes de receber os dados.

### 5.2. Observação sobre conexões SSH adicionais

O túnel permanente mantém a porta remota `8765` ocupada.

Se outra conexão SSH tentar estabelecer o mesmo `RemoteForward`, poderá apresentar:

```text
Warning: remote port forwarding failed for listen port 8765
```

Isso indica uma tentativa de reservar uma porta que já está sendo utilizada. O túnel mantido pelo serviço continua sendo o responsável pelo encaminhamento.

## 6. Configuração do túnel SSH permanente

### 6.1. Criar o serviço

Arquivo:

```text
~/.config/systemd/user/clipboard-tunnel.service
```

Conteúdo:

```ini
[Unit]
Description=SSH Remote Clipboard Tunnel
After=network-online.target clipboard-receiver.service
Wants=network-online.target
Requires=clipboard-receiver.service

[Service]
Type=simple
ExecStart=/usr/bin/ssh -NT servidor
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
```

Funcionamento:

- `-N`: não executa comandos remotos.
- `-T`: não aloca terminal.
- `servidor`: utiliza as configurações de `~/.ssh/config`.
- `Restart=always`: reinicia o processo quando ele termina.
- `RestartSec=5`: aguarda cinco segundos antes de tentar novamente.
- `Requires`: associa o funcionamento do túnel ao serviço receptor.

O serviço mantém uma conexão SSH independente dos terminais interativos.

### 6.2. Ativar o túnel

```bash
systemctl --user daemon-reload
systemctl --user enable --now clipboard-tunnel.service
```

Verificar:

```bash
systemctl --user status clipboard-tunnel.service
```

Estado esperado:

```text
Active: active (running)
```

Consultar os registros:

```bash
journalctl --user -u clipboard-tunnel.service -n 30 --no-pager
```

**Importante:** o estado `active (running)` sozinho não garante que o encaminhamento reverso foi estabelecido. É necessário verificar também a porta remota.

## 7. Configuração do LazyVim no servidor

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
```

### Funcionamento

O evento `TextYankPost` é executado após uma operação de yank.

O callback:

1. Obtém o conteúdo por meio de `vim.v.event.regcontents`.
2. Normaliza o conteúdo para uma lista de linhas.
3. Preserva a quebra de linha em operações linewise (`V`).
4. Inicia o Netcat.
5. Envia o conteúdo para a porta `8765` do servidor.
6. Fecha a entrada do processo para finalizar o envio.

O SSH transporta os dados até o notebook.

**Importante:** não é necessário configurar OSC 52 nesse fluxo.

## 8. Configuração do LazyVim no notebook

Arquivo:

```text
~/.config/nvim/lua/config/options.lua
```

Adicionar:

```lua
vim.opt.clipboard = "unnamedplus"
```

Essa configuração permite que o Neovim local utilize o clipboard do sistema operacional.

Como o notebook utiliza Wayland, o Neovim local pode acessar o conteúdo recebido por meio de `wl-copy`.

## 9. Testes e validações

### 9.1. Teste do clipboard local

No notebook:

```bash
printf 'teste clipboard' | wl-copy
wl-paste
```

Resultado esperado:

```text
teste clipboard
```

**Resultado:** aprovado.

### 9.2. Teste do receptor

No notebook, verificar:

```bash
ss -ltnp | grep 8765
```

Resultado observado:

```text
LISTEN 0 1 127.0.0.1:8765
```

**Resultado:** aprovado.

### 9.3. Teste direto do servidor

No servidor:

```bash
printf 'Teste direto do servidor' | nc -N 127.0.0.1 8765
```

No notebook:

```bash
wl-paste
```

Resultado observado:

```text
Teste direto do servidor
```

**Resultado:** aprovado.

### 9.4. Teste do Neovim remoto

No Neovim do servidor, copiar uma linha:

```vim
yy
```

No notebook:

```bash
wl-paste
```

Resultado observado:

```text
# Email Service
```

**Resultado:** aprovado.

### 9.5. Teste do serviço receptor

```bash
systemctl --user status clipboard-receiver.service
```

Resultado observado:

```text
Active: active (running)
```

**Resultado:** aprovado.

### 9.6. Teste do túnel permanente

```bash
systemctl --user status clipboard-tunnel.service
```

Resultado observado:

```text
Active: active (running)
```

**Resultado:** aprovado.

### 9.7. Verificação da porta remota

No servidor:

```bash
ss -ltn | grep 8765
```

Resultado observado:

```text
LISTEN 0 4096 127.0.0.1:8765 0.0.0.0:*
```

**Resultado:** aprovado. O encaminhamento reverso está estabelecido.

### 9.8. Teste de persistência

Foi iniciado o procedimento para verificar o comportamento após fechar uma sessão SSH interativa.

O objetivo é confirmar que o túnel mantido pelo serviço independente continua funcionando.

**Resultado:** ainda em validação.

## 10. Utilização

Depois da configuração, não é necessário iniciar manualmente o receptor ou o túnel.

Os serviços são iniciados automaticamente no login do Ubuntu.

A utilização habitual permanece:

```bash
ssh renato@servidor
```

No Neovim remoto:

| Operação | Resultado |
|---|---|
| `yy` | Copia a linha para o clipboard local |
| `y` | Copia a seleção para o clipboard local |
| `Ctrl + Shift + V` no Ubuntu | Cola o conteúdo recebido |
| `p` no Neovim local | Cola o conteúdo recebido |

## 11. Limitações e considerações

- O notebook precisa estar ligado e com a sessão do usuário ativa.
- O receptor depende da disponibilidade do Wayland e do `wl-copy`.
- O túnel depende de uma conexão SSH funcional.
- O conteúdo é transportado pela conexão SSH criptografada.
- O mecanismo não depende de OSC 52.
- Não é necessário utilizar tmux.
- Não é necessário trocar o terminal Ptyxis.
- O receptor escuta exclusivamente em `127.0.0.1`.
- O túnel permanente utiliza a porta remota `8765`.
- Uma segunda conexão SSH que tente reservar a mesma porta poderá receber um aviso de falha no encaminhamento.
- O callback atual trata explicitamente a quebra de linha para operações linewise. O comportamento de seleções blockwise ainda precisa ser validado.
- O mecanismo envia os yanks realizados no Neovim remoto para o clipboard local, independentemente do registrador utilizado.

## 12. Pendências

1. Concluir o teste de persistência após fechar uma sessão SSH interativa.
2. Testar a reconexão automática após interrupção da conexão SSH.
3. Testar seleções characterwise, linewise e blockwise.
4. Testar yanks de arquivos maiores.
5. Testar a integração completa com `p` no Neovim local.
6. Avaliar tratamento de erros e disponibilidade do receptor.
7. Avaliar o comportamento dos serviços após suspensão e retomada do notebook.

## 13. Resultado

A integração entre o Neovim remoto e o clipboard do Ubuntu local está funcionando.

A inicialização automática foi configurada com dois serviços `systemd --user`:

- `clipboard-receiver.service`: mantém o receptor local disponível.
- `clipboard-tunnel.service`: mantém o encaminhamento SSH ativo e tenta restabelecer a conexão em caso de falha.

Os testes de envio direto e de yank no Neovim remoto foram concluídos com sucesso.

O objetivo é manter o fluxo habitual de trabalho, sem precisar iniciar manualmente processos adicionais para utilizar o clipboard remoto.
