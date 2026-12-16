# Clipboard bidirecional do Neovim via SSH

## 1. Objetivo

Permitir a comunicação bidirecional entre o clipboard do Ubuntu local e o Neovim (LazyVim) executado em um servidor remoto.

A integração permite:

**Servidor → notebook**
- Copiar textos com `y` no Neovim remoto.
- Colar em aplicativos do Ubuntu com `Ctrl + Shift + V`.
- Colar no Neovim local com `p`.

**Notebook → servidor**
- Copiar textos em qualquer aplicativo local.
- Colar no Neovim remoto com `p` ou `P`.

A solução preserva o ambiente existente, sem exigir:
- Troca do terminal Ptyxis.
- Utilização do tmux.
- OSC 52.
- Plugins adicionais do Neovim.

A comunicação é realizada por meio de encaminhamento reverso de portas SSH, com serviços gerenciados pelo `systemd --user`.

## 2. Ambiente

### 2.1. Notebook (máquina local)

- Sistema operacional: Ubuntu.
- Sessão gráfica: Wayland.
- Terminal: Ptyxis.
- Editor: Neovim com LazyVim.
- Clipboard: `wl-copy` e `wl-paste`.
- Comunicação: OpenBSD Netcat (`nc`) e `socat`.
- Gerenciamento dos processos: `systemd --user`.

Dependências:

```bash
command -v wl-copy
command -v wl-paste
command -v nc
command -v socat
```

Resultados:

```text
/usr/bin/wl-copy
/usr/bin/wl-paste
/usr/bin/nc
/usr/bin/socat
```

Instalação do `socat`, caso necessário:

```bash
sudo apt install socat
```

### 2.2. Servidor remoto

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

A solução utiliza duas conexões de encaminhamento reverso SSH, cada uma responsável por um sentido da comunicação.

São utilizados três serviços independentes no notebook:

1. `clipboard-receiver.service`: recebe os dados enviados pelo servidor e atualiza o clipboard do Wayland.
2. `clipboard-reader.service`: disponibiliza o conteúdo atual do clipboard local para conexões provenientes do servidor.
3. `clipboard-tunnel.service`: mantém o túnel SSH permanente, encaminhando as duas portas.

### 3.1. Fluxo servidor → notebook

```text
NOTEBOOK (Ubuntu / Wayland)
│
├── clipboard-receiver.service
│   └── nc -l 127.0.0.1:8765
│       └── wl-copy
│
└── clipboard-tunnel.service
    └── ssh -NT servidor
        │
        │ RemoteForward 8765
        │
        ▼
    SSH criptografado
        │
        ▼
SERVIDOR REMOTO
│
└── Neovim / LazyVim
    │
    └── TextYankPost
        │
        └── nc -N 127.0.0.1 8765
            │
            └── Envia o conteúdo copiado
```

O evento `TextYankPost` captura o conteúdo copiado no Neovim remoto e o envia para a porta `8765`.

O SSH transporta os dados até o notebook, onde o Netcat recebe o conteúdo e o encaminha para `wl-copy`.

### 3.2. Fluxo notebook → servidor

```text
NOTEBOOK (Ubuntu / Wayland)
│
├── Clipboard do sistema
│   └── wl-paste
│
├── clipboard-reader.service
│   └── socat
│       └── TCP-LISTEN 127.0.0.1:8766
│           └── Executa wl-paste a cada conexão
│
└── clipboard-tunnel.service
    └── SSH RemoteForward 8766
        │
        ▼
    SSH criptografado
        │
        ▼
SERVIDOR REMOTO
│
└── Neovim / LazyVim
    │
    └── Mapeamentos p e P
        │
        └── nc -N 127.0.0.1 8766
            │
            └── Recebe o conteúdo do notebook
```

O serviço `clipboard-reader.service` utiliza o `socat` para aceitar conexões na porta `8766`.

A cada nova conexão, o `socat` executa `wl-paste --no-newline`, consultando o clipboard naquele momento.

Isso evita o problema de manter uma leitura antiga do clipboard aberta entre diferentes solicitações.

O Neovim remoto utiliza Netcat para solicitar o conteúdo e realizar a colagem.

## 4. Configuração do notebook

### 4.1. Dependências

Verificar os programas necessários:

```bash
command -v wl-copy
command -v wl-paste
command -v nc
command -v socat
```

Instalar o `socat`, caso não esteja disponível:

```bash
sudo apt install socat
```

O ambiente utiliza OpenBSD Netcat, disponível no Ubuntu.

### 4.2. Diretório dos serviços

Os arquivos ficam em:

```text
~/.config/systemd/user/
```

Criar o diretório:

```bash
mkdir -p ~/.config/systemd/user
```

### 4.3. Serviço receptor: clipboard-receiver.service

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

### 4.4. Serviço de leitura: clipboard-reader.service

Arquivo:

```text
~/.config/systemd/user/clipboard-reader.service
```

Conteúdo:

```ini
[Unit]
Description=SSH Remote Clipboard Reader
After=graphical-session.target

[Service]
Type=simple
ExecStart=/usr/bin/socat TCP-LISTEN:8766,bind=127.0.0.1,reuseaddr,fork EXEC:/usr/bin/wl-paste\ --no-newline
Restart=always
RestartSec=1

[Install]
WantedBy=default.target
```

Funcionamento:

1. O `socat` permanece escutando na porta `8766`.
2. Aguarda uma conexão proveniente do encaminhamento SSH.
3. Aceita a conexão.
4. Executa um novo processo `wl-paste --no-newline`.
5. Envia o conteúdo atual do clipboard pela conexão.
6. Permite novas conexões sem encerrar o serviço principal.

A opção `fork` permite atender conexões independentes.

A consulta ao clipboard acontece a cada solicitação, garantindo que o conteúdo recebido seja atualizado.

**Importante:** a versão inicial utilizava `wl-paste` diretamente em um pipeline com Netcat. Essa implementação foi substituída porque mantinha uma leitura antiga do clipboard, fazendo com que a primeira solicitação pudesse receber conteúdo desatualizado.

A implementação final utiliza `socat` para executar `wl-paste` somente após aceitar cada conexão.

### 4.5. Ativar os serviços

Depois de criar os dois arquivos:

```bash
systemctl --user daemon-reload
systemctl --user enable --now clipboard-receiver.service
systemctl --user enable --now clipboard-reader.service
```

Verificar:

```bash
systemctl --user status clipboard-receiver.service
systemctl --user status clipboard-reader.service
```

Estado esperado:

```text
Active: active (running)
```

Os serviços são iniciados automaticamente no login do usuário.

## 5. Configuração SSH

O encaminhamento reverso é configurado no notebook, pois é ele que inicia a conexão SSH com o servidor.

Arquivo:

```text
~/.ssh/config
```

Configuração final:

```sshconfig
Host servidor
    HostName 100.80.25.28
    User renato
    RemoteForward 8765 127.0.0.1:8765
    RemoteForward 8766 127.0.0.1:8766
```

Descrição:

- `Host servidor`: identifica a conexão pelo apelido.
- `HostName`: endereço Tailscale do servidor.
- `User`: usuário utilizado na autenticação.
- `RemoteForward 8765`: encaminha o fluxo de cópia do servidor para o notebook.
- `RemoteForward 8766`: encaminha as solicitações de leitura do servidor para o notebook.

Caso já exista um bloco `Host servidor`, acrescentar as diretivas necessárias ao bloco existente, evitando configurações duplicadas.

### 5.1. Funcionamento das portas

**Porta 8765:**

```sshconfig
RemoteForward 8765 127.0.0.1:8765
```

- Escuta em `127.0.0.1:8765` no servidor.
- Encaminha os dados para `127.0.0.1:8765` no notebook.
- Utilizada para enviar conteúdo ao `wl-copy`.

**Porta 8766:**

```sshconfig
RemoteForward 8766 127.0.0.1:8766
```

- Escuta em `127.0.0.1:8766` no servidor.
- Encaminha as solicitações para `127.0.0.1:8766` no notebook.
- Utilizada para consultar o clipboard por meio do `wl-paste`.

As duas portas são acessíveis somente localmente em cada máquina.

### 5.2. Observação sobre conexões SSH adicionais

O túnel permanente mantém as portas remotas `8765` e `8766` reservadas.

Se outra conexão SSH utilizar o mesmo alias `servidor`, ela também tentará estabelecer os dois encaminhamentos.

Isso poderá apresentar avisos como:

```text
Warning: remote port forwarding failed for listen port 8765
```

ou:

```text
Warning: remote port forwarding failed for listen port 8766
```

Isso ocorre porque o encaminhamento já está estabelecido pela conexão permanente.

O aviso não significa necessariamente que a sessão SSH interativa falhou. O túnel permanente continua sendo responsável pela comunicação enquanto estiver ativo.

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

A mesma conexão transporta os dois encaminhamentos reversos.

### 6.2. Ativar o túnel

```bash
systemctl --user daemon-reload
systemctl --user enable --now clipboard-tunnel.service
```

Verificar:

```bash
systemctl --user status clipboard-tunnel.service
```

Consultar os registros:

```bash
journalctl --user -u clipboard-tunnel.service -n 30 --no-pager
```

**Importante:** `active (running)` não garante, isoladamente, que os dois encaminhamentos reversos foram estabelecidos. É necessário verificar as portas no servidor.

### 6.3. Reiniciar após alterações no SSH

Sempre que modificar `~/.ssh/config`, reiniciar o túnel:

```bash
systemctl --user restart clipboard-tunnel.service
```

## 7. Configuração do LazyVim no servidor

Arquivo:

```text
~/.config/nvim/lua/config/autocmds.lua
```

Configuração final:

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
```

### 7.1. Fluxo de cópia

O evento `TextYankPost` é executado após uma operação de yank.

O callback:

1. Obtém o conteúdo por meio de `vim.v.event.regcontents`.
2. Normaliza o conteúdo para uma lista de linhas.
3. Junta as linhas utilizando `\n`.
4. Preserva a quebra de linha em operações linewise (`V`).
5. Inicia o Netcat.
6. Envia o conteúdo para a porta `8765`.
7. Fecha a entrada do processo para finalizar o envio.

O SSH transporta os dados até o notebook, onde `wl-copy` atualiza o clipboard do Wayland.

### 7.2. Fluxo de colagem

A função `paste_remote_clipboard`:

1. Inicia o Netcat para consultar a porta `8766`.
2. Aguarda o conteúdo enviado pelo notebook.
3. Verifica se houve erro na comunicação.
4. Atualiza o registrador padrão do Neovim (`"`).
5. Executa a operação de colagem solicitada.

Os mapeamentos são:

```lua
vim.keymap.set("n", "p", ...)
vim.keymap.set("n", "P", ...)
```

O argumento `before` determina se a colagem será realizada antes ou depois do cursor.

A função também preserva a contagem numérica utilizada na operação.

**Importante:** esses mapeamentos substituem o comportamento nativo de `p` e `P` no modo normal do Neovim remoto. As operações passam a consultar o clipboard do notebook.

## 8. Configuração do LazyVim no notebook

Arquivo:

```text
~/.config/nvim/lua/config/options.lua
```

Configuração:

```lua
vim.opt.clipboard = "unnamedplus"
```

Essa opção permite que o Neovim local utilize o clipboard do sistema operacional.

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

No notebook:

```bash
ss -ltnp | grep 8765
```

Resultado observado:

```text
127.0.0.1:8765
```

**Resultado:** aprovado.

### 9.3. Teste direto do servidor → notebook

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

### 9.4. Teste de yank no Neovim remoto

No Neovim do servidor:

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

### 9.7. Verificação da porta remota 8765

No servidor:

```bash
ss -ltn | grep 8765
```

Resultado observado:

```text
LISTEN 0 4096 127.0.0.1:8765 0.0.0.0:*
```

**Resultado:** aprovado.

### 9.8. Teste da porta remota 8766

No servidor:

```bash
ss -ltn | grep 8766
```

Resultado observado:

```text
LISTEN 0 4096 127.0.0.1:8766 0.0.0.0:*
```

**Resultado:** aprovado.

### 9.9. Teste inicial da leitura do clipboard

Foi identificado um problema na implementação inicial do serviço leitor: o `wl-paste` era iniciado junto com o serviço, fazendo com que uma solicitação posterior pudesse receber o conteúdo anterior.

O problema foi resolvido substituindo a implementação por `socat`, que executa um novo `wl-paste` a cada conexão.

### 9.10. Teste de leitura atualizada

No notebook:

```bash
printf 'clipboard-atualizado-987' | wl-copy
```

No servidor:

```bash
nc -N 127.0.0.1 8766
```

Resultado observado:

```text
clipboard-atualizado-987
```

Em seguida, no notebook:

```bash
printf 'segunda-leitura-54321' | wl-copy
```

No servidor:

```bash
nc -N 127.0.0.1 8766
```

Resultado observado:

```text
segunda-leitura-54321
```

**Resultado:** aprovado.

Duas solicitações consecutivas receberam conteúdos diferentes, confirmando que o serviço consulta o clipboard atualizado a cada conexão.

### 9.11. Teste de colagem no Neovim remoto

Com o conteúdo:

```text
segunda-leitura-54321
```

no clipboard do notebook, foram testados os mapeamentos no Neovim remoto:

- `p`: colagem depois do cursor.
- `P`: colagem antes do cursor.

**Resultado:** aprovado. A colagem do clipboard local funcionou no Neovim remoto.

### 9.12. Teste da comunicação bidirecional

Os dois sentidos foram testados:

| Origem | Destino | Resultado |
|---|---|---|
| Neovim remoto | Clipboard do notebook | Aprovado |
| Aplicativos do notebook | Neovim remoto | Aprovado |

**Resultado geral:** comunicação bidirecional funcionando.

## 10. Utilização

Depois da configuração, não é necessário iniciar manualmente os serviços ou o túnel.

Os três serviços são iniciados automaticamente no login do usuário no Ubuntu.

A conexão habitual permanece:

```bash
ssh renato@servidor
```

### 10.1. Copiar no servidor e colar no notebook

No Neovim remoto:

```vim
yy
```

O conteúdo é enviado automaticamente para o clipboard local.

No Ubuntu, utilizar:

```text
Ctrl + Shift + V
```

Ou colar em qualquer aplicativo que utilize o clipboard do sistema.

### 10.2. Copiar no notebook e colar no servidor

Copiar normalmente em qualquer aplicativo local.

No Neovim remoto:

```text
p
```

Para colar antes do cursor:

```text
P
```

A consulta é feita no momento da colagem, portanto utiliza o conteúdo atual do clipboard do notebook.

## 11. Gerenciamento e diagnóstico

### 11.1. Consultar o estado dos serviços

No notebook:

```bash
systemctl --user status clipboard-receiver.service
systemctl --user status clipboard-reader.service
systemctl --user status clipboard-tunnel.service
```

### 11.2. Reiniciar os serviços

Receptor:

```bash
systemctl --user restart clipboard-receiver.service
```

Leitor:

```bash
systemctl --user restart clipboard-reader.service
```

Túnel:

```bash
systemctl --user restart clipboard-tunnel.service
```

### 11.3. Consultar os registros

```bash
journalctl --user -u clipboard-receiver.service -n 30 --no-pager
journalctl --user -u clipboard-reader.service -n 30 --no-pager
journalctl --user -u clipboard-tunnel.service -n 30 --no-pager
```

### 11.4. Verificar as portas locais

No notebook:

```bash
ss -ltnp | grep -E '8765|8766'
```

### 11.5. Verificar as portas remotas

No servidor:

```bash
ss -ltn | grep -E '8765|8766'
```

As duas portas devem aparecer vinculadas a `127.0.0.1`.

### 11.6. Testar a comunicação servidor → notebook

No servidor:

```bash
printf 'teste-servidor' | nc -N 127.0.0.1 8765
```

No notebook:

```bash
wl-paste --no-newline
```

### 11.7. Testar a comunicação notebook → servidor

No notebook:

```bash
printf 'teste-notebook' | wl-copy
```

No servidor:

```bash
nc -N 127.0.0.1 8766
```

Resultado esperado:

```text
teste-notebook
```

## 12. Limitações e considerações

- O notebook precisa estar ligado e com a sessão do usuário ativa.
- O receptor depende da disponibilidade do Wayland e do `wl-copy`.
- O leitor depende da disponibilidade do `wl-paste`.
- O serviço leitor depende do `socat`.
- O túnel depende de uma conexão SSH funcional.
- O conteúdo é transportado pela conexão SSH criptografada.
- Os serviços escutam exclusivamente em `127.0.0.1`.
- O mecanismo não depende de OSC 52.
- Não é necessário utilizar tmux.
- Não é necessário trocar o terminal Ptyxis.
- O túnel permanente utiliza as portas remotas `8765` e `8766`.
- Uma segunda conexão SSH que tente reservar as mesmas portas poderá receber avisos de falha no encaminhamento.
- O callback de cópia trata explicitamente a quebra de linha para operações linewise (`V`).
- O comportamento de seleções blockwise ainda precisa de validação específica.
- O mecanismo envia os yanks realizados no Neovim remoto para o clipboard local, independentemente do registrador utilizado.
- Os mapeamentos remotos `p` e `P` consultam o clipboard local e substituem o comportamento nativo dessas teclas no modo normal.

## 13. Pendências e melhorias futuras

1. Testar a persistência após fechar uma sessão SSH interativa.
2. Testar a reconexão automática após interrupção da conexão SSH.
3. Testar seleções characterwise, linewise e blockwise.
4. Testar yanks de arquivos maiores.
5. Avaliar o tratamento de falhas durante a comunicação.
6. Avaliar o comportamento dos serviços após suspensão e retomada do notebook.
7. Avaliar a necessidade de configurar parâmetros de keepalive SSH para detectar conexões interrompidas que permaneçam abertas.
8. Atualizar o tratamento de erros dos mapeamentos para situações em que o notebook ou o túnel estejam indisponíveis.

## 14. Resultado final

A integração bidirecional entre o Neovim remoto e o clipboard do Ubuntu local está implementada e funcionando.

A arquitetura utiliza:

**Notebook:**
- `clipboard-receiver.service`: recebe os dados enviados pelo servidor.
- `clipboard-reader.service`: disponibiliza o clipboard atualizado para o servidor.
- `clipboard-tunnel.service`: mantém os dois encaminhamentos reversos SSH.

**Servidor:**
- `TextYankPost`: envia os yanks para o notebook.
- Mapeamento `p`: consulta o clipboard local e cola depois do cursor.
- Mapeamento `P`: consulta o clipboard local e cola antes do cursor.

**Portas:**
- `8765`: servidor → notebook.
- `8766`: notebook → servidor.

Os testes de comunicação nos dois sentidos e de colagem no Neovim remoto foram concluídos com sucesso.

A solução preserva o fluxo habitual de trabalho, mantém o ambiente original e não exige inicialização manual dos processos após o login do usuário no Ubuntu.
