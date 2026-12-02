# ~/.bashrc: executed by bash(1) for non-login shells.
# see /usr/share/doc/bash/examples/startup-files (in the package bash-doc)
# for examples

# If not running interactively, don't do anything
case $- in
    *i*) ;;
      *) return;;
esac

# don't put duplicate lines or lines starting with space in the history.
# See bash(1) for more options
HISTCONTROL=ignoreboth

# append to the history file, don't overwrite it
shopt -s histappend

# for setting history length see HISTSIZE and HISTFILESIZE in bash(1)
HISTSIZE=1000
HISTFILESIZE=2000

# check the window size after each command and, if necessary,
# update the values of LINES and COLUMNS.
shopt -s checkwinsize

# If set, the pattern "**" used in a pathname expansion context will
# match all files and zero or more directories and subdirectories.
#shopt -s globstar

# make less more friendly for non-text input files, see lesspipe(1)
#[ -x /usr/bin/lesspipe ] && eval "$(SHELL=/bin/sh lesspipe)"

# set variable identifying the chroot you work in (used in the prompt below)
if [ -z "${debian_chroot:-}" ] && [ -r /etc/debian_chroot ]; then
    debian_chroot=$(cat /etc/debian_chroot)
fi

# set a fancy prompt (non-color, unless we know we "want" color)
case "$TERM" in
    xterm-color|*-256color) color_prompt=yes;;
esac

# uncomment for a colored prompt, if the terminal has the capability; turned
# off by default to not distract the user: the focus in a terminal window
# should be on the output of commands, not on the prompt
force_color_prompt=yes

if [ -n "$force_color_prompt" ]; then
    if [ -x /usr/bin/tput ] && tput setaf 1 >&/dev/null; then
	# We have color support; assume it's compliant with Ecma-48
	# (ISO/IEC-6429). (Lack of such support is extremely rare, and such
	# a case would tend to support setf rather than setaf.)
	color_prompt=yes
    else
	color_prompt=
    fi
fi


# override default virtualenv indicator in prompt
VIRTUAL_ENV_DISABLE_PROMPT=1

# If this is an xterm set the title to user@host:dir
case "$TERM" in
xterm*|rxvt*)
    TP_TITLE='\[\e]0;${debian_chroot:+($debian_chroot)}\u@\h: \w\a\]'
    ;;
*)
    TP_TITLE=''
    ;;
esac

# PS1 Control
# Same styles as zshrc: 0 no IP | 1 main IP | 2 all IPs | 3 main IP + date | 4 all IPs + date
# 5 Mac: (user🔥host) (~/path) >
# "off" keeps the shell's own prompt (set it in ~/.tp_local).
# TPrompt, TP_IP / TP_IPS and tp-prompt come from tprc.sh; tprc.sh applies
# the saved style when it loads. PS1 reads $TP_IP live, so it is only
# rebuilt when the style changes.
tp_set_prompt() {
    [ "$TP_COLOR" = yes ] || return 0
    # Remember the shell's own prompt the first time TP replaces it
    if [ "$TPrompt" = off ]; then
        [ -n "${TP_OWN_PS1+x}" ] && PS1=$TP_OWN_PS1
        return 0
    fi
    [ -z "${TP_OWN_PS1+x}" ] && TP_OWN_PS1=$PS1
    if [ "$TPrompt" = 5 ]; then
        PROMPT_DIRTRIM=0
        PS1="${TP_TITLE}\[\033[0;34m\](\[\033[1;36m\]\u🔥\h\[\033[1;34m\]) (\[\033[1;36m\]\w\[\033[1;34m\])\[\033[0;34m\] >\[\033[0m\] "
        return 0
    fi
    PROMPT_DIRTRIM=5
    local f u sym ip='' date=''
    local r='\[\033[0m\]' b='\[\033[0;1m\]'
    if [ "$EUID" -eq 0 ]; then
        f='\[\033[0;34m\]'; u='\[\033[1;36m\]'; sym='💀'
    else
        f='\[\033[0;32m\]'; u='\[\033[1;34m\]'; sym='㉿'
    fi
    case $TPrompt in
        1|3) ip="─(${r}\${TP_IP}${f})" ;;
        2)   ip="─(${r}\${TP_IPS}${f})" ;;
        4)   ip="─(${r}\${TP_IPS// | /|}${f})" ;;
    esac
    case $TPrompt in
        3|4) date="-(${r}\D{%m/%d/%y}${f})-(${r}\D{%l:%M%p}${f})" ;;
    esac
    PS1="${TP_TITLE}${f}┌──\${debian_chroot:+(\$debian_chroot)──}\${VIRTUAL_ENV:+(${b}\$(basename \"\$VIRTUAL_ENV\")${f})}(${u}\u${sym}\h${f})${ip}${date}-[${b}\w${f}]\n└─\[\033[1;34m\]\\\$${r} "
}

TP_COLOR=$color_prompt
if [ "$color_prompt" != yes ]; then
    PS1="${TP_TITLE}"'${debian_chroot:+($debian_chroot)}\u@\h:\w\$ '
fi
unset color_prompt force_color_prompt

# Refresh the prompt IPs before every prompt
case ";${PROMPT_COMMAND:-};" in
    *";tp_ip;"*) ;;
    *) PROMPT_COMMAND="tp_ip${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;;
esac

# colored GCC warnings and errors
#export GCC_COLORS='error=01;31:warning=01;35:note=01;36:caret=01;32:locus=01:quote=01'


########################################
#### TP SECTION
########################################

# TP_HOME is set to the repo path by TP-Fresh.sh when it deploys this file.
# Shared TP config (PATH, functions, aliases) lives in $TP_HOME/tprc.sh.
TP_HOME="/opt/TonyPajamas"
if [ -f "$TP_HOME/tprc.sh" ]; then
    source "$TP_HOME/tprc.sh"
else
    echo "TP: $TP_HOME/tprc.sh not found - re-run TP-Fresh.sh from the repo"
fi

# Alias definitions.
# You may want to put all your additions into a separate file like
# ~/.bash_aliases, instead of adding them here directly.
# See /usr/share/doc/bash-doc/examples in the bash-doc package.

if [ -f ~/.bash_aliases ]; then
    . ~/.bash_aliases
fi

# enable programmable completion features (you don't need to enable
# this, if it's already enabled in /etc/bash.bashrc and /etc/profile
# sources /etc/bash.bashrc).
if ! shopt -oq posix; then
  if [ -f /usr/share/bash-completion/bash_completion ]; then
    . /usr/share/bash-completion/bash_completion
  elif [ -f /etc/bash_completion ]; then
    . /etc/bash_completion
  fi
fi
