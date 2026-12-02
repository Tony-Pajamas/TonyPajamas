
########################################
#
# Shared TP shell, sourced by both ~/.zshrc and ~/.bashrc.
#
# Lives in the repo ($TP_HOME), so tp-update picks up changes here directly.
# Keep it working in zsh and bash (including macOS bash 3.2).
# Shell-only parts (options, keys, completion, history, prompt rendering)
# stay in zshrc / bashrc. Each of those defines tp_set_prompt for its shell.
#
# Machine-only additions go in ~/.tp_local (sourced at the end, not in the repo).
#
########################################

########################################
#### PATH + Tools
########################################

# tp_path_add <dir> - append to PATH once (safe to re-source)
tp_path_add() {
    case ":$PATH:" in
        *":$1:"*) ;;
        *) PATH="$PATH:$1" ;;
    esac
}

for tp_d in /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin \
            /usr/games /usr/local/games "$HOME/.local/bin"; do
    tp_path_add "$tp_d"
done
unset tp_d

# Go: only set GOROOT for a manual /usr/local/go install, so a packaged
# (apt / brew) Go is not pointed at a missing toolchain.
if [ -d /usr/local/go ]; then
    export GOROOT=/usr/local/go
    tp_path_add "$GOROOT/bin"
fi
export GOPATH="$HOME/go-workspace"
tp_path_add "$GOPATH/bin"
export PATH


########################################
#### Colors
########################################

if command -v dircolors >/dev/null 2>&1; then
    # GNU / Linux
    if [ -r ~/.dircolors ]; then
        eval "$(dircolors -b ~/.dircolors)"
    else
        eval "$(dircolors -b)"
    fi
    alias ls='ls --color=auto'
    alias diff='diff --color=auto'
    alias ip='ip --color=auto'
else
    # macOS / BSD ls
    export CLICOLOR=1
fi
alias grep='grep --color=auto'
alias egrep='grep -E --color=auto'
alias fgrep='grep -F --color=auto'

export LESS_TERMCAP_mb=$'\E[1;31m'     # begin blink
export LESS_TERMCAP_md=$'\E[1;36m'     # begin bold
export LESS_TERMCAP_me=$'\E[0m'        # reset bold/blink
export LESS_TERMCAP_so=$'\E[01;33m'    # begin reverse video
export LESS_TERMCAP_se=$'\E[0m'        # reset reverse video
export LESS_TERMCAP_us=$'\E[1;32m'     # begin underline
export LESS_TERMCAP_ue=$'\E[0m'        # reset underline


########################################
#### Prompt Data
########################################

# Prompt style is saved in ~/.tp_prompt. Switch with: tp-prompt <0-5|off>  (or t0-t5, toff)
#   0 no IP | 1 main IP | 2 all IPs | 3 main IP + date | 4 all IPs + date
#   5 Mac: (user🔥host) (~/path) >
#   off - leave the prompt alone: the shell keeps its own (put yours in ~/.tp_local)
TPrompt=$(cat ~/.tp_prompt 2>/dev/null || echo 1)

# IPs shown in the prompt. tp_ip runs before every prompt (zsh precmd,
# bash PROMPT_COMMAND), so a VPN that comes up mid-session shows straight away.
#   TP_IP  - main IP: tun0 (VPN) if up, else the default-route source address
#   TP_IPS - every non-loopback IPv4 except Docker bridges, joined with " | "
TP_IP=''
TP_IPS=''
tp_ip() {
    if command -v ip >/dev/null 2>&1; then
        TP_IP=$(command ip -4 -o addr show dev tun0 2>/dev/null | awk '{sub(/\/.*/, "", $4); print $4; exit}')
        [ -z "$TP_IP" ] && TP_IP=$(command ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") {print $(i+1); exit}}')
        TP_IPS=$(command ip -4 -o addr show scope global 2>/dev/null | awk '$2 !~ /^(docker[0-9]|br-)/ {sub(/\/.*/, "", $4); s = s (s ? " | " : "") $4} END {print s}')
    else
        # macOS / BSD: no iproute2
        local iface
        iface=$(command route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
        TP_IP=$(command ipconfig getifaddr "$iface" 2>/dev/null)
        TP_IPS=$(command ifconfig 2>/dev/null | awk '/inet / && $2 !~ /^127\./ {s = s (s ? " | " : "") $2} END {print s}')
    fi
}


########################################
#### TP Functions
########################################

# tp-update - pull the latest repo, redeploy rc files, reload this shell
# A regular user pulls a root-owned repo (e.g. /opt/TonyPajamas) through sudo.
tp-update() {
    if [ -w "$TP_HOME/.git" ]; then
        git -C "$TP_HOME" pull --ff-only || return
    else
        sudo git -C "$TP_HOME" pull --ff-only || return
    fi
    bash "$TP_HOME/TP-Fresh.sh" --rc || return
    if [ -n "${ZSH_VERSION:-}" ]; then
        source ~/.zshrc
    else
        source ~/.bashrc
    fi
}

# tp-prompt <0-5|off> - switch prompt style now and keep it for new shells
tp-prompt() {
    case $1 in
        [0-5]|off) ;;
        *)
            echo "Current prompt: $TPrompt"
            echo "Usage: tp-prompt <0-5|off>  (0 no IP, 1 main IP, 2 all IPs, 3 main IP + date, 4 all IPs + date, 5 Mac, off keep own prompt)"
            return 1
            ;;
    esac
    TPrompt=$1
    echo "$1" > ~/.tp_prompt
    tp_set_prompt
}

# ns  - all TCP sockets: LISTEN highlighted, ESTAB green
# nsp - TCP listeners reachable off-box (not loopback)
# nsl - TCP listeners on loopback only
# Uses ss (iproute2); falls back to lsof where ss is missing (macOS).
# Piped ss can't see the terminal width and squeezes to 80 columns, so run it
# with -H (no header) and realign with column -t under our own header.
tp_ss_table() {
    { echo 'State Recv-Q Send-Q Local:Port Peer:Port Process'; cat; } |
        if command -v column >/dev/null 2>&1; then column -t; else cat; fi
}
ns() {
    if command -v ss >/dev/null 2>&1; then
        command ss -Hantp | tp_ss_table | grep --color=always -e '^' -e 'LISTEN' | GREP_COLORS='mt=01;32' grep --color=always -e '^' -e 'ESTAB'
    else
        command lsof -nP -iTCP | grep --color=always -e '^' -e 'LISTEN' | GREP_COLORS='mt=01;32' grep --color=always -e '^' -e 'ESTABLISHED'
    fi
}
tp_listeners() {  # $1: public | local
    if command -v ss >/dev/null 2>&1; then
        command ss -Hltnp | awk -v want="$1" '{lo = ($4 ~ /^(127\.|\[::1\]|\[::ffff:127\.)/)} (want == "local") == lo' | tp_ss_table
    else
        command lsof -nP -iTCP -sTCP:LISTEN | awk -v want="$1" 'NR == 1 {print; next} {lo = ($9 ~ /^(127\.|\[::1\]|localhost)/)} (want == "local") == lo'
    fi | grep --color=always -e '^' -e 'LISTEN'
}
nsp() { tp_listeners public; }
nsl() { tp_listeners local; }

# listen [port] - TCP listener, wrapped in rlwrap for line editing if present.
# Default port 443. Linux nc uses -lvnp; BSD/macOS nc uses -lvn.
listen() {
    local port="${1:-443}" pre=""
    command -v rlwrap >/dev/null 2>&1 && pre="rlwrap"
    if [ "$(uname -s)" = "Darwin" ]; then
        $pre nc -lvn "$port"
    else
        $pre nc -lvnp "$port"
    fi
}

# b64e [text] - base64-encode args, or stdin if none. No line wrapping.
b64e() {
    { [ $# -gt 0 ] && printf '%s' "$*" || cat; } | base64 | tr -d '\n'
    echo
}

# b64d [text] - base64-decode args, or stdin if none.
b64d() {
    local flag='-d'
    base64 --help >/dev/null 2>&1 || flag='-D'   # GNU uses -d, BSD uses -D
    { [ $# -gt 0 ] && printf '%s' "$*" || cat; } | base64 "$flag"
    echo
}

# ps-b64 <command> - encode a command for PowerShell -enc (UTF-16LE base64).
ps-b64() {
    if [ $# -eq 0 ]; then
        echo "Usage: ps-b64 <powershell command>"
        return 1
    fi
    printf '%s' "$*" | iconv -t UTF-16LE | base64 | tr -d '\n'
    echo
}


########################################
#### TP Aliases
########################################

# ls
alias ll='ls -ahl'
alias la='ls -A'
alias l='ls -CF'

# Network
if command -v ip >/dev/null 2>&1; then
    alias ipconfig='ip -c -br addr'
    alias ipc='ip -c -br addr'
else
    # macOS / BSD: no iproute2 (leave the native macOS ipconfig alone)
    alias ipc='ifconfig | grep inet | grep -v inet6'
fi
alias public='echo "$(curl -s https://ipinfo.io/ip) | $(curl -s https://ipinfo.io/region) | $(curl -s https://ipinfo.io/country)"'

# Tools
alias simple='python3 "$TP_HOME/Mains/SimpleHTTPServerWithUpload.py"'
alias pyenv='python3 -m venv venv;source venv/bin/activate'

# TP
alias TPRC='tp-update'
alias t0='tp-prompt 0'
alias t1='tp-prompt 1'
alias t2='tp-prompt 2'
alias t3='tp-prompt 3'
alias t4='tp-prompt 4'
alias t5='tp-prompt 5'
alias toff='tp-prompt off'


########################################
#### Load
########################################

# Machine-local additions (not in the repo)
if [ -f ~/.tp_local ]; then
    source ~/.tp_local
fi

# Apply the saved prompt style (tp_set_prompt comes from zshrc / bashrc)
tp_set_prompt
