#!/usr/bin/env bash

########################################
#
# TP-Fresh.sh - TP machine setup
#
#
# Usage:
#   ./TP-Fresh.sh          full setup: tool check, rc files, folders
#   ./TP-Fresh.sh --rc     only redeploy rc files (used by tp-update)
#   ./TP-Fresh.sh --check  only run the tool check
#   --user <name>         set up that user's rc files and folders instead
#                          of your own (run as root), e.g.
#                          ./TP-Fresh.sh --rc --user tp
#
# Author: Tony Pajamas
# Date: 2026
#
########################################

set -uo pipefail

########## Globals ##########

# The repo is wherever this script lives; the rc files are pointed at it.
TP_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# Whose shell gets set up. --user changes these.
TARGET_USER="$(id -un)"
TARGET_HOME="$HOME"
TARGET_OWNER=""   # user:group to chown new files to; empty = current user

case "$(uname -s)" in
	Darwin) OS="macos" ;;
	Linux)  OS="linux" ;;
	*)      OS="unknown" ;;
esac

########## Tool List ##########
#
# One entry per tool:  "check|debian package|brew package"
#   check  - a command name, or an absolute path for a file/dir check
#   "-"    - no package on that platform (shown as a manual install)
#
# Add or remove tools here.

TOOLS=(
	"git|git|git"
	"curl|curl|curl"
	"wget|wget|wget"
	"zsh|zsh|zsh"
	"python3|python3|python"
	"locate|plocate|-"
	"ss|iproute2|-"
	"pipx|pipx|pipx"
	"jq|jq|jq"
	"/usr/share/seclists|seclists|-"
)

########## Output ##########

if [ -t 1 ] && command -v tput >/dev/null 2>&1 && tput setaf 1 >/dev/null 2>&1; then
	C_RED="$(tput setaf 1)"; C_GREEN="$(tput setaf 2)"; C_YELLOW="$(tput setaf 3)"
	C_CYAN="$(tput setaf 6)"; C_BOLD="$(tput bold)"; C_RESET="$(tput sgr0)"
else
	C_RED=""; C_GREEN=""; C_YELLOW=""; C_CYAN=""; C_BOLD=""; C_RESET=""
fi

# sprint <+|-|!|?> <message>
function sprint {
	case "$1" in
		+) echo "${C_GREEN}${C_BOLD}[+]${C_RESET} $2" ;;
		-) echo "${C_RED}${C_BOLD}[-]${C_RESET} $2" ;;
		!) echo "${C_YELLOW}${C_BOLD}[!]${C_RESET} $2" ;;
		*) echo "${C_CYAN}${C_BOLD}[*]${C_RESET} $2" ;;
	esac
}

function section {
	echo ""
	echo "${C_BOLD}---- $1 ----${C_RESET}"
}

########## Functions ##########

# Check every entry in TOOLS, then print one install command for the missing ones.
function check_tools {
	section "Tool Check"

	local entry check deb brew pkg found
	local missing_pkgs="" manual=""

	for entry in "${TOOLS[@]}"; do
		IFS='|' read -r check deb brew <<< "$entry"

		if [ "${check:0:1}" = "/" ]; then
			[ -e "$check" ] && found="$check" || found=""
		else
			found="$(command -v "$check" 2>/dev/null)"
		fi

		if [ -n "$found" ]; then
			sprint + "$check: $found"
			continue
		fi

		if [ "$OS" = "macos" ]; then pkg="$brew"; else pkg="$deb"; fi

		if [ "$pkg" = "-" ] || [ -z "$pkg" ]; then
			sprint - "$check: missing (no package for $OS, install manually)"
			manual="$manual $check"
		else
			sprint - "$check: missing (package: $pkg)"
			missing_pkgs="$missing_pkgs $pkg"
		fi
	done

	if [ -n "$missing_pkgs" ]; then
		echo ""
		sprint ! "Install missing packages with:"
		if [ "$OS" = "macos" ]; then
			echo "    brew install${missing_pkgs}"
		else
			echo "    apt-get update && apt-get install -y${missing_pkgs}"
		fi
	fi

	if [ -n "$manual" ]; then
		[ -z "$missing_pkgs" ] && echo ""
		sprint ! "Manual install needed:${manual}"
		if [ "$OS" = "macos" ] && [[ " $manual " == *" ss "* ]]; then
			echo "    (ss is Linux-only; the ns/nsp/nsl helpers use lsof on macOS)"
		fi
	fi

	if [ -z "$missing_pkgs" ] && [ -z "$manual" ]; then
		echo ""
		sprint + "All tools present"
	fi
}

# deploy_file <source> <dest>
# Copies an rc file into place with TP_HOME pointed at this repo.
# Backs up the old file only when the content changes.
function deploy_file {
	local src="$1" dest="$2" tmp

	if [ ! -f "$src" ]; then
		sprint - "Missing in repo: $src"
		return 1
	fi

	# Never write through a symlink: as root in another user's home that
	# could overwrite any file on the box.
	if [ -L "$dest" ]; then
		sprint - "$dest: is a symlink, skipped"
		return 1
	fi

	tmp="$(mktemp)" || return 1
	sed "s|^TP_HOME=.*|TP_HOME=\"$TP_HOME\"|" "$src" > "$tmp"

	if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
		rm -f "$tmp"
		sprint + "$dest: already up to date"
		return 0
	fi

	if [ -f "$dest" ]; then
		local backup="$dest.bak.$(date +%Y%m%d-%H%M%S)"
		cp -p "$dest" "$backup"
		sprint ! "$dest: backed up to $backup"
	fi

	# cat into place (not mv) so the file keeps its owner and mode.
	cat "$tmp" > "$dest" && rm -f "$tmp"
	[ -n "$TARGET_OWNER" ] && chown "$TARGET_OWNER" "$dest"
	sprint + "$dest: deployed from $src"
}

function deploy_rc {
	section "RC Files"

	if command -v zsh >/dev/null 2>&1; then
		deploy_file "$TP_HOME/zshrc" "$TARGET_HOME/.zshrc"
	else
		sprint - "zsh not installed: skipped ~/.zshrc"
	fi

	if command -v bash >/dev/null 2>&1; then
		deploy_file "$TP_HOME/bashrc" "$TARGET_HOME/.bashrc"
	else
		sprint - "bash not installed: skipped ~/.bashrc"
	fi
}

function make_dirs {
	section "TP Folders"

	local d
	for d in "$TARGET_HOME/Works" "$TARGET_HOME/Works/Mains"; do
		if [ -L "$d" ]; then
			sprint - "$d: is a symlink, skipped"
		elif [ -d "$d" ]; then
			sprint + "$d: exists"
		elif mkdir "$d"; then
			[ -n "$TARGET_OWNER" ] && chown "$TARGET_OWNER" "$d"
			sprint + "$d: created"
		else
			sprint - "$d: could not create"
		fi
	done
}

# set_target_user <name> - point setup at another user's home
function set_target_user {
	local u="$1" home=""

	case "$u" in
		""|-*|*[!A-Za-z0-9._-]*)
			sprint - "Invalid username: '$u'"
			exit 1
			;;
	esac

	if [ "$OS" = "macos" ]; then
		home="$(dscl . -read "/Users/$u" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
	else
		home="$(getent passwd "$u" | cut -d: -f6)"
	fi

	if [ -z "$home" ] || [ ! -d "$home" ]; then
		sprint - "User '$u' not found, or has no home directory"
		exit 1
	fi

	# Your own user needs no root and no chown.
	[ "$u" = "$(id -un)" ] && return 0

	if [ "$(id -u)" -ne 0 ]; then
		sprint - "--user $u needs root. Please re-run with sudo or as root."
		exit 1
	fi

	TARGET_USER="$u"
	TARGET_HOME="$home"
	TARGET_OWNER="$u:$(id -gn "$u")"
}

function usage {
	sed -n '/^# Usage:/,/^#$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

########## Main ##########

if [ "$OS" = "unknown" ]; then
	sprint - "Unsupported OS: $(uname -s). Debian-family Linux or macOS only."
	exit 1
fi

MODE="full"
USER_ARG=""
while [ $# -gt 0 ]; do
	case "$1" in
		--rc)       MODE="rc" ;;
		--check)    MODE="check" ;;
		-u|--user)
			if [ $# -lt 2 ]; then
				sprint - "--user needs a username"
				exit 1
			fi
			USER_ARG="$2"
			shift
			;;
		-h|--help)  usage; exit 0 ;;
		*)          sprint - "Unknown option: $1"; usage; exit 1 ;;
	esac
	shift
done

[ -n "$USER_ARG" ] && set_target_user "$USER_ARG"

if [ "$OS" = "linux" ] && ! command -v apt-get >/dev/null 2>&1; then
	sprint ! "apt-get not found: install commands below assume a Debian-family system"
fi

case "$MODE" in
	check)
		check_tools
		;;
	rc)
		deploy_rc
		;;
	full)
		sprint ? "TP-Fresh: $OS, repo at $TP_HOME, setting up $TARGET_USER ($TARGET_HOME)"
		check_tools
		deploy_rc
		make_dirs
		echo ""
		if [ -n "$TARGET_OWNER" ]; then
			sprint + "COMPLETE: log in as $TARGET_USER (e.g. 'su - $TARGET_USER') to load the new config"
		else
			sprint + "COMPLETE: run 'exec zsh' (or 'source ~/.zshrc') to load the new config"
		fi
		;;
esac
