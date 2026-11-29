#!/bin/sh
# Boson installer, served at https://get.boson.chat:
#
#   curl -fsSL https://get.boson.chat | sh             asks: the app, or a server
#   curl -fsSL https://get.boson.chat/app | sh         the Boson app on this computer
#   curl -fsSL https://get.boson.chat/server | sudo sh self-host a Boson server
#   curl -fsSL https://get.boson.chat | sudo sh -s -- --yes   (as before: a server)
#
# The app (Linux x86_64, FreeBSD amd64/arm64): installs what it needs to run
# (GTK 4, WebKitGTK 6.0, GStreamer) with the system's package manager (apt,
# dnf, pacman, zypper or pkg) after asking, downloads
# the newest release from GitHub, checks it against the release's
# SHA256SUMS.txt and puts it in ~/.local (for the user that ran sudo or
# doas, when run with one), with a menu entry and the boson:// link handler. The app
# updates itself from there. Run as root without sudo, it installs for
# everyone under /opt/boson (/usr/local/boson on FreeBSD) instead.
#
# A server: hands over to boson-chat/stack's install.sh, which checks the
# host, installs Docker if needed and starts the setup wizard. Options this
# script doesn't know (--dir, --image, --port, --edge, --firewall, …) go to
# that installer, so the old one-liners keep working.
#
# Options:
#   --app            install the app (no question)
#   --server         self-host a server (no question)
#   -y, --yes        don't ask (install packages, go ahead)
#   --uninstall      remove the app (your settings and chats in
#                    ~/.config/Boson stay)
#   --version vX.Y.Z install that app release instead of the newest
#   --no-deps        don't install packages (the app)
#   -h, --help       this text
#
# Without a terminal (CI, cloud-init) and without --app, it installs a
# server, as get.boson.chat always did. NO_COLOR=1 turns colors off.
set -eu

BOSON_MODE=${BOSON_MODE:-}

REPO=boson-chat/boson
STACK_SCRIPT=https://raw.githubusercontent.com/boson-chat/stack/main/install.sh
WEB_APP=https://chat.boson.chat
DOWNLOADS=https://boson.chat/download
ASSET=
OS=

YES=false
UNINSTALL=false
NO_DEPS=false
VERSION=
PASS=
EXIT_CODE=0

# ---- arguments -----------------------------------------------------------------
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
while [ $# -gt 0 ]; do
	case "$1" in
	--app) BOSON_MODE=app ;;
	--server) BOSON_MODE=server ;;
	-y | --yes) YES=true; PASS="$PASS --yes" ;;
	--uninstall) BOSON_MODE=app; UNINSTALL=true ;;
	--no-deps) NO_DEPS=true ;;
	--version) VERSION=${2:?--version needs a release, like v0.107.0}; shift ;;
	-h | --help)
		if [ -f "$0" ]; then sed -n '2,33p' "$0" | sed 's/^# \{0,1\}//'
		else echo "Options: --app, --server, --yes, --uninstall, --version vX.Y.Z, --no-deps. See https://get.boson.chat/install.sh"; fi
		exit 0 ;;
	--dir | --image | --port)
		PASS="$PASS $1 $(q "${2:?$1 needs a value}")"; shift
		[ -n "$BOSON_MODE" ] || BOSON_MODE=server ;;
	*)
		PASS="$PASS $(q "$1")"
		[ -n "$BOSON_MODE" ] || BOSON_MODE=server ;;
	esac
	shift
done
case "$VERSION" in '' | v*) ;; *) VERSION=v$VERSION ;; esac

# ---- the terminal --------------------------------------------------------------
# TTY: a terminal to ask on (stdin is the script when piped, so /dev/tty).
TTY=false
if (: </dev/tty) 2>/dev/null && [ -t 1 ]; then TTY=true; fi
ESC=$(printf '\033')
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
	B="${ESC}[1m" D="${ESC}[2m" R="${ESC}[0m"
	ACC="${ESC}[38;5;208m" OK="${ESC}[38;5;114m" BAD="${ESC}[38;5;203m" HI="${ESC}[38;5;222m"
	HIDE="${ESC}[?25l" SHOW="${ESC}[?25h" CLR="${ESC}[K"
	FANCY=$TTY
else
	B='' D='' R='' ACC='' OK='' BAD='' HI='' HIDE='' SHOW='' CLR=''
	FANCY=false
fi

STTY=
TMP=
cleanup() {
	[ -n "$STTY" ] && stty "$STTY" </dev/tty 2>/dev/null
	[ -n "$SHOW" ] && printf '%s' "$SHOW"
	[ -n "$TMP" ] && rm -rf "$TMP"
	return 0
}
trap cleanup EXIT
trap 'cleanup; printf "\n"; exit 130' INT TERM

say() { printf '%s\n' "$*"; }
note() { printf '  %s%s%s\n' "$D" "$*" "$R"; }
warn() { printf '  %s!%s %s\n' "$HI" "$R" "$*"; }
die() { printf '\n  %s✗%s %s\n\n' "$BAD" "$R" "$*" >&2; exit 1; }

banner() {
	if [ -n "$ACC" ]; then
		c1="${ESC}[38;5;202m" c2="${ESC}[38;5;208m" c3="${ESC}[38;5;214m" c4="${ESC}[38;5;215m" c5="${ESC}[38;5;221m"
		printf '\n'
		printf '  %s█▀▀▄ %s█▀▀█ %s█▀▀▀ %s█▀▀█ %s█▄  █%s\n' "$c1" "$c2" "$c3" "$c4" "$c5" "$R"
		printf '  %s█▀▀▄ %s█  █ %s▀▀▀█ %s█  █ %s█ ▀▄█%s\n' "$c1" "$c2" "$c3" "$c4" "$c5" "$R"
		printf '  %s▀▀▀  %s▀▀▀▀ %s▀▀▀▀ %s▀▀▀▀ %s▀   ▀%s\n' "$c1" "$c2" "$c3" "$c4" "$c5" "$R"
		printf '  %schat, voice and video, on IRC%s\n\n' "$D" "$R"
	else
		printf '\nBoson installer\n\n'
	fi
}

# confirm QUESTION [default y|n]: yes with --yes.
confirm() {
	$YES && return 0
	$TTY || die "$1 Re-run with --yes to answer yes without a terminal."
	def=${2:-y}
	if [ "$def" = y ]; then hint="Y/n"; else hint="y/N"; fi
	printf '  %s?%s %s %s[%s]%s ' "$ACC" "$R" "$1" "$D" "$hint" "$R"
	read -r reply </dev/tty || reply=
	case "${reply:-$def}" in [yY] | [yY][eE][sS]) return 0 ;; esac
	return 1
}

# key: one keypress from the terminal (raw mode is on): up, down, enter, a
# digit, q, or what was typed.
key() {
	k=$(dd bs=1 count=1 2>/dev/null </dev/tty) || k=
	case "$k" in
	"$ESC")
		k2=$(dd bs=1 count=2 2>/dev/null </dev/tty) || k2=
		case "$k2" in "[A" | OA) echo up ;; "[B" | OB) echo down ;; *) echo other ;; esac ;;
	'') echo enter ;;
	k | K) echo up ;;
	j | J) echo down ;;
	*) printf '%s\n' "$k" ;;
	esac
}

# menu TITLE "label|description" …: sets CHOICE to the number picked. Arrow
# keys (or j/k) and Enter, or the option's number; q quits.
menu() {
	title=$1; shift
	n=$#
	CHOICE=1
	printf '  %s%s%s\n' "$B" "$title" "$R"
	if ! $FANCY || ! STTY=$(stty -g </dev/tty 2>/dev/null); then
		STTY=
		say ""
		i=1
		for o in "$@"; do
			printf '  %s) %s\n     %s%s%s\n' "$i" "${o%%|*}" "$D" "${o#*|}" "$R"
			i=$((i + 1))
		done
		while :; do
			printf '\n  Choose 1-%s: ' "$n"
			read -r CHOICE </dev/tty || exit 1
			case "$CHOICE" in *[!0-9]* | '') continue ;; esac
			[ "$CHOICE" -ge 1 ] && [ "$CHOICE" -le "$n" ] && return 0
		done
	fi
	printf '  %s↑/↓ to move, Enter to choose%s\n\n' "$D" "$R"
	stty -icanon -echo min 1 time 0 </dev/tty
	printf '%s' "$HIDE"
	menu_draw "$@"
	while :; do
		k=$(key)
		case "$k" in
		up) CHOICE=$((CHOICE > 1 ? CHOICE - 1 : n)) ;;
		down) CHOICE=$((CHOICE < n ? CHOICE + 1 : 1)) ;;
		enter | ' ') break ;;
		q | Q) exit 130 ;;
		[1-9]) if [ "$k" -le "$n" ]; then CHOICE=$k; menu_redraw "$@"; break; fi ;;
		esac
		menu_redraw "$@"
	done
	stty "$STTY" </dev/tty
	STTY=
	printf '%s' "$SHOW"
}
menu_redraw() { printf '%s[%sA' "$ESC" $(($# * 3)); menu_draw "$@"; }
menu_draw() {
	i=1
	for o in "$@"; do
		if [ "$i" = "$CHOICE" ]; then
			printf '\r%s  %s❯ %s%s%s\n' "$CLR" "$ACC" "$B" "${o%%|*}" "$R"
			printf '\r%s    %s%s\n\r%s\n' "$CLR" "${o#*|}" "$R" "$CLR"
		else
			printf '\r%s    %s%s\n' "$CLR" "${o%%|*}" "$R"
			printf '\r%s    %s%s%s\n\r%s\n' "$CLR" "$D" "${o#*|}" "$R" "$CLR"
		fi
		i=$((i + 1))
	done
}

# step LABEL COMMAND…: runs it with a spinner (its output in a log, shown
# when it fails).
step() {
	label=$1; shift
	log="$TMP/step.log"
	if ! $FANCY; then
		printf '  • %s…\n' "$label"
		if "$@" >"$log" 2>&1; then return 0; fi
		sed 's/^/    /' "$log" | tail -n 25 >&2
		die "$label failed."
	fi
	("$@") >"$log" 2>&1 </dev/null &
	pid=$!
	printf '%s' "$HIDE"
	i=0
	while kill -0 "$pid" 2>/dev/null; do
		case $i in
		0) f='⠋' ;; 1) f='⠙' ;; 2) f='⠹' ;; 3) f='⠸' ;; 4) f='⠼' ;;
		5) f='⠴' ;; 6) f='⠦' ;; 7) f='⠧' ;; 8) f='⠇' ;; *) f='⠏' ;;
		esac
		printf '\r%s  %s%s%s %s' "$CLR" "$ACC" "$f" "$R" "$label"
		i=$(((i + 1) % 10))
		sleep 0.08 2>/dev/null || sleep 1
	done
	if wait "$pid"; then rc=0; else rc=$?; fi
	printf '%s' "$SHOW"
	if [ "$rc" = 0 ]; then
		printf '\r%s  %s✓%s %s\n' "$CLR" "$OK" "$R" "$label"
		return 0
	fi
	printf '\r%s  %s✗%s %s\n' "$CLR" "$BAD" "$R" "$label"
	sed 's/^/    /' "$log" | tail -n 25 >&2
	die "$label failed (the output is above)."
}
done_line() { printf '  %s✓%s %s\n' "$OK" "$R" "$*"; }

# fetch URL FILE
fetch() {
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --retry 3 -o "$2" "$1"
	elif command -v wget >/dev/null 2>&1; then
		wget -q -O "$2" "$1"
	else
		echo "needs curl or wget" >&2
		return 1
	fi
}

# SUDO: sudo, or doas where that's what there is (FreeBSD often).
SUDO=sudo
command -v sudo >/dev/null 2>&1 || ! command -v doas >/dev/null 2>&1 || SUDO=doas
as_root() {
	if [ "$(id -u)" = 0 ]; then "$@"; else $SUDO "$@"; fi
}

# uid_of PATH: its owner (GNU stat, then BSD stat).
uid_of() { stat -c %u "$1" 2>/dev/null || stat -f %u "$1" 2>/dev/null; }

# ---- a server ------------------------------------------------------------------
# shellcheck disable=SC2120 # its arguments come from PASS (eval set --)
server() {
	say "  Handing over to the server installer (boson-chat/stack)…"
	say ""
	TMP=$(mktemp -d)
	fetch "$STACK_SCRIPT" "$TMP/install.sh" || die "couldn't download the server installer from $STACK_SCRIPT"
	# shellcheck disable=SC2086 # PASS is quoted words
	eval "set -- $PASS"
	if sh "$TMP/install.sh" "$@"; then EXIT_CODE=0; else EXIT_CODE=$?; fi
	exit "$EXIT_CODE"
}

# ---- the app -------------------------------------------------------------------
os_field() { (. /etc/os-release 2>/dev/null && eval "printf '%s' \"\${$1:-}\""); }

# Who it's for, and where it goes.
app_paths() {
	TARGET_USER=$(id -un)
	SYSTEM=false
	if [ "$(id -u)" = 0 ]; then
		by=${SUDO_USER:-${DOAS_USER:-}}
		if [ -n "$by" ] && [ "$by" != root ]; then
			TARGET_USER=$by
		else
			SYSTEM=true
		fi
	fi
	if $SYSTEM && [ "$OS" = freebsd ]; then
		APP_DIR=/usr/local/boson
		BIN_DIR=/usr/local/bin
		DESKTOP_DIR=/usr/local/share/applications
		ICON_DIR=/usr/local/share/icons/hicolor/512x512/apps
	elif $SYSTEM; then
		APP_DIR=/opt/boson
		BIN_DIR=/usr/local/bin
		DESKTOP_DIR=/usr/share/applications
		ICON_DIR=/usr/share/icons/hicolor/512x512/apps
	else
		HOME_DIR=$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f6)
		HOME_DIR=${HOME_DIR:-$HOME}
		if [ "$TARGET_USER" = "$(id -un)" ]; then
			DATA_HOME=${XDG_DATA_HOME:-$HOME_DIR/.local/share}
		else
			DATA_HOME=$HOME_DIR/.local/share
		fi
		APP_DIR=$DATA_HOME/boson
		BIN_DIR=$HOME_DIR/.local/bin
		DESKTOP_DIR=$DATA_HOME/applications
		ICON_DIR=$DATA_HOME/icons/hicolor/512x512/apps
	fi
}

# as_user COMMAND…: as the user it's installed for.
as_user() {
	if [ "$(id -u)" = 0 ] && ! $SYSTEM && [ "$TARGET_USER" != root ]; then
		if command -v runuser >/dev/null 2>&1; then
			runuser -u "$TARGET_USER" -- "$@"
		elif command -v sudo >/dev/null 2>&1; then
			sudo -u "$TARGET_USER" -- "$@"
		else
			doas -u "$TARGET_USER" "$@"
		fi
	else
		"$@"
	fi
}

have_libs() {
	if [ "$OS" = freebsd ]; then
		command -v pkg >/dev/null 2>&1 || return 1
		for p in $PKGS; do pkg info -e "$p" 2>/dev/null || return 1; done
		return 0
	fi
	command -v ldconfig >/dev/null 2>&1 || PATH=$PATH:/sbin:/usr/sbin
	libs=$(ldconfig -p 2>/dev/null) || return 1
	for l in libgtk-4.so.1 libwebkitgtk-6.0.so.4 libjavascriptcoregtk-6.0.so.1 libsoup-3.0.so.0; do
		case "$libs" in *"$l "*) ;; *) return 1 ;; esac
	done
}

# deps_plan: PKG_CMD (the install command) and PKGS for this distro.
deps_plan() {
	id=$(os_field ID)
	like=$(os_field ID_LIKE)
	PRETTY=$(os_field PRETTY_NAME)
	PRETTY=${PRETTY:-$id}
	PKG_CMD='' PKGS=''
	if [ "$OS" = freebsd ]; then
		PRETTY="FreeBSD $(freebsd-version -u 2>/dev/null || uname -r)"
		PKG_CMD=pkg
		PKGS="gtk4 webkit2-gtk_60 gstreamer1-plugins-good xdg-utils"
		return
	fi
	for f in $id $like; do
		case "$f" in
		debian | ubuntu)
			PKG_CMD=apt
			PKGS="libgtk-4-1 libwebkitgtk-6.0-4 gstreamer1.0-plugins-base gstreamer1.0-plugins-good xdg-utils"
			return ;;
		fedora | rhel | centos)
			PKG_CMD=dnf
			PKGS="gtk4 webkitgtk6.0 gstreamer1-plugins-base gstreamer1-plugins-good xdg-utils"
			[ "$id" = fedora ] || PKGS="epel-release (if needed) $PKGS"
			return ;;
		arch)
			PKG_CMD=pacman
			PKGS="gtk4 webkitgtk-6.0 gst-plugins-base gst-plugins-good xdg-utils"
			return ;;
		suse | opensuse)
			PKG_CMD=zypper
			PKGS="libgtk-4-1 libwebkitgtk-6_0-4 gstreamer-plugins-base gstreamer-plugins-good xdg-utils"
			return ;;
		esac
	done
}

too_old() {
	[ "$OS" != freebsd ] || die "pkg has no webkit2-gtk_60 here (it's in FreeBSD 14 and later's
    packages). Meanwhile, Boson runs in the browser: $WEB_APP"
	die "$PRETTY doesn't have WebKitGTK 6.0, which the Boson app needs.
    It's in Ubuntu 22.04+, Debian 12+, Fedora 39+, Arch, openSUSE Tumbleweed
    and RHEL/Alma/Rocky 10 (with EPEL). Meanwhile, Boson runs in the browser: $WEB_APP"
}

install_deps() {
	case "$PKG_CMD" in
	apt)
		export DEBIAN_FRONTEND=noninteractive
		as_root apt-get update -q
		apt-cache policy libwebkitgtk-6.0-4 2>/dev/null | grep -q 'Candidate: [0-9]' || return 3
		# shellcheck disable=SC2086
		as_root apt-get install -y -q $PKGS ;;
	dnf)
		if ! dnf -q info webkitgtk6.0 >/dev/null 2>&1; then
			# RHEL, Alma, Rocky, CentOS Stream: it comes with EPEL.
			[ "$(os_field ID)" != fedora ] || return 3
			as_root dnf install -y -q epel-release || return 3
			dnf -q info webkitgtk6.0 >/dev/null 2>&1 || return 3
		fi
		# shellcheck disable=SC2086
		as_root dnf install -y -q ${PKGS#epel-release (if needed) } ;;
	pacman)
		pacman -Si webkitgtk-6.0 >/dev/null 2>&1 || as_root pacman -Sy --noconfirm
		# shellcheck disable=SC2086
		as_root pacman -S --needed --noconfirm $PKGS ;;
	pkg)
		export ASSUME_ALWAYS_YES=yes
		as_root env ASSUME_ALWAYS_YES=yes pkg bootstrap -y >/dev/null 2>&1 || true
		as_root env ASSUME_ALWAYS_YES=yes pkg update -q
		pkg rquery %n webkit2-gtk_60 >/dev/null 2>&1 || return 3
		# shellcheck disable=SC2086
		as_root env ASSUME_ALWAYS_YES=yes pkg install -y $PKGS ;;
	zypper)
		zypper -q info libwebkitgtk-6_0-4 2>/dev/null | grep -q '^Name' || return 3
		# shellcheck disable=SC2086
		as_root zypper --non-interactive -q install $PKGS ;;
	esac
}

latest_version() {
	if command -v curl >/dev/null 2>&1; then
		url=$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest")
	else
		url=$(wget -q --max-redirect=5 -S -O /dev/null "https://github.com/$REPO/releases/latest" 2>&1 |
			sed -n 's/^ *[Ll]ocation: *//p' | tail -n 1 | tr -d '\r')
	fi
	v=${url##*/}
	case "$v" in v[0-9]*) printf '%s' "$v" ;; *) return 1 ;; esac
}

download() {
	base="https://github.com/$REPO/releases/download/$VERSION"
	fetch "$base/$ASSET" "$TMP/$ASSET"
	fetch "$base/SHA256SUMS.txt" "$TMP/SHA256SUMS.txt"
}

verify() {
	want=$(sed -n "s/^\([0-9a-f]\{64\}\) [ *]$ASSET\$/\1/p" "$TMP/SHA256SUMS.txt" | head -n 1)
	[ -n "$want" ] || { echo "SHA256SUMS.txt has no line for $ASSET"; return 1; }
	if command -v sha256sum >/dev/null 2>&1; then
		got=$(sha256sum "$TMP/$ASSET" | cut -d' ' -f1)
	elif command -v sha256 >/dev/null 2>&1; then
		got=$(sha256 -q "$TMP/$ASSET")
	else
		got=$(shasum -a 256 "$TMP/$ASSET" | cut -d' ' -f1)
	fi
	[ "$got" = "$want" ] || { echo "checksum mismatch: got $got, want $want"; return 1; }
	tar -xzf "$TMP/$ASSET" -C "$TMP"
	[ -x "$TMP/Boson/boson" ] || { echo "the archive has no Boson/boson"; return 1; }
}

place() {
	mkdir -p "$APP_DIR" "$BIN_DIR" "$DESKTOP_DIR" "$ICON_DIR"
	# Beside it first, then renamed over: a running copy keeps working.
	cp "$TMP/Boson/boson" "$APP_DIR/.boson.new"
	chmod 755 "$APP_DIR/.boson.new"
	mv -f "$APP_DIR/.boson.new" "$APP_DIR/boson"
	cp "$TMP/Boson/boson.png" "$APP_DIR/boson.png"
	cp "$TMP/Boson/boson.png" "$ICON_DIR/boson.png"
	ln -sf "$APP_DIR/boson" "$BIN_DIR/boson"
	sed -e "s|^Exec=.*|Exec=\"$APP_DIR/boson\" %u|" -e "s|^Icon=.*|Icon=$APP_DIR/boson.png|" \
		"$TMP/Boson/boson.desktop" >"$DESKTOP_DIR/boson.desktop"
	chmod 644 "$DESKTOP_DIR/boson.desktop" "$APP_DIR/boson.png" "$ICON_DIR/boson.png"
	if [ "$(id -u)" = 0 ] && ! $SYSTEM; then
		group=$(id -gn "$TARGET_USER")
		for p in "$APP_DIR" "$BIN_DIR/boson" "$DESKTOP_DIR/boson.desktop" "$ICON_DIR/boson.png"; do
			chown -hR "$TARGET_USER:$group" "$p"
		done
		# Directories this run made under the home, too.
		for p in "$BIN_DIR" "$DESKTOP_DIR" "$HOME_DIR/.local" "$HOME_DIR/.local/share" "$HOME_DIR/.local/share/icons"; do
			[ -d "$p" ] && [ "$(uid_of "$p")" = 0 ] && chown "$TARGET_USER:$group" "$p"
		done
		for p in "$DATA_HOME/icons/hicolor" "$DATA_HOME/icons/hicolor/512x512" "$ICON_DIR"; do
			[ -d "$p" ] && [ "$(uid_of "$p")" = 0 ] && chown "$TARGET_USER:$group" "$p"
		done
	fi
	return 0
}

register() {
	command -v update-desktop-database >/dev/null 2>&1 && { as_user update-desktop-database "$DESKTOP_DIR" 2>/dev/null || true; }
	if ! $SYSTEM && command -v xdg-mime >/dev/null 2>&1; then
		as_user env HOME="$HOME_DIR" xdg-mime default boson.desktop x-scheme-handler/boson 2>/dev/null || true
	fi
	command -v gtk-update-icon-cache >/dev/null 2>&1 && { gtk-update-icon-cache -q -t "${ICON_DIR%/512x512/apps}" 2>/dev/null || true; }
	return 0
}

uninstall() {
	app_paths
	if [ ! -e "$APP_DIR/boson" ] && [ ! -e "$DESKTOP_DIR/boson.desktop" ]; then
		say "  The Boson app isn't installed in $APP_DIR."
		exit 0
	fi
	confirm "Remove the Boson app from $APP_DIR?" || exit 1
	rm -rf "$APP_DIR"
	[ -L "$BIN_DIR/boson" ] && rm -f "$BIN_DIR/boson"
	rm -f "$DESKTOP_DIR/boson.desktop" "$ICON_DIR/boson.png"
	register
	done_line "Removed the Boson app."
	if $SYSTEM; then
		note "Each user's settings and chats stay in their ~/.config/Boson."
	else
		note "Your settings and chats stay in $HOME_DIR/.config/Boson (delete it to remove them too)."
	fi
	say ""
	exit 0
}

app() {
	case "$(uname -s)" in
	Linux) OS=linux ;;
	FreeBSD) OS=freebsd ;;
	Darwin) say "  On a Mac, get Boson from $DOWNLOADS (or use $WEB_APP)."; say ""; exit 0 ;;
	*BSD | DragonFly) say "  There's no Boson app for $(uname -s) yet (there is for FreeBSD). Boson runs in the browser: $WEB_APP"; say ""; exit 0 ;;
	*) die "This installs the Boson app on Linux and FreeBSD. For $(uname -s), see $DOWNLOADS" ;;
	esac
	$UNINSTALL && uninstall
	case "$OS:$(uname -m)" in
	*:x86_64 | *:amd64) ASSET=Boson-$OS-x86_64.tar.gz ;;
	freebsd:arm64 | freebsd:aarch64) ASSET=Boson-freebsd-arm64.tar.gz ;;
	linux:*) die "The Boson app for Linux is built for x86_64 so far (this is $(uname -m)).
    Boson runs in the browser meanwhile: $WEB_APP" ;;
	*) die "The Boson app for FreeBSD is built for amd64 and arm64 (this is $(uname -m)).
    Boson runs in the browser meanwhile: $WEB_APP" ;;
	esac
	app_paths
	TMP=$(mktemp -d)

	printf '  %sInstalling the Boson app%s' "$B" "$R"
	if $SYSTEM; then printf ' for everyone on this computer\n'; else printf ' for %s\n' "$TARGET_USER"; fi
	note "to $APP_DIR"
	say ""

	# What it needs to run.
	deps_plan
	if have_libs; then
		done_line "GTK 4 and WebKitGTK 6.0 are installed"
	elif $NO_DEPS; then
		warn "Not installing packages (--no-deps): Boson needs GTK 4 and WebKitGTK 6.0."
	elif [ -z "$PKG_CMD" ]; then
		warn "$PRETTY: install GTK 4, WebKitGTK 6.0 and GStreamer's base and good plugins"
		warn "with your package manager; Boson won't start without them."
	else
		say "  Boson needs a few system packages ($PKG_CMD):"
		printf '%s\n' "$PKGS" | fold -s -w 66 | while IFS= read -r line; do note "  $line"; done
		if [ "$(id -u)" != 0 ]; then
			command -v "$SUDO" >/dev/null 2>&1 || die "Installing them needs root, and there's no sudo or doas. Run this as root, or install them and re-run with --no-deps."
		fi
		if confirm "Install them now?"; then
			if [ "$(id -u)" != 0 ] && [ "$SUDO" = sudo ] && ! sudo -n true 2>/dev/null; then
				note "sudo will ask for your password."
				sudo -v </dev/tty || die "sudo didn't work, so the packages weren't installed."
			elif [ "$(id -u)" != 0 ] && [ "$SUDO" = doas ] && ! doas -n true 2>/dev/null; then
				# doas has no -v to remember the password, so: root for the whole run.
				die "Installing them needs root: run this with doas (… | doas sh), or install them and re-run with --no-deps."
			fi
			if (install_deps) >"$TMP/deps.log" 2>&1 </dev/null; then rc=0; else rc=$?; fi
			if [ "$rc" != 0 ]; then
				[ "$rc" = 3 ] && too_old
				sed 's/^/    /' "$TMP/deps.log" | tail -n 25 >&2
				die "Installing the packages failed (the output is above)."
			fi
			done_line "Installed the system packages"
		else
			warn "Skipped. Boson won't start until they're installed."
		fi
	fi

	for t in tar gzip mktemp; do
		command -v "$t" >/dev/null 2>&1 || die "needs $t: install it with your package manager and run this again."
	done
	command -v sha256sum >/dev/null 2>&1 || command -v sha256 >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 ||
		die "needs sha256sum (coreutils): install it and run this again."
	command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 ||
		die "needs curl or wget: install one and run this again."
	if [ -z "$VERSION" ]; then
		VERSION=$(latest_version) || die "couldn't find the newest release on github.com/$REPO"
	fi
	step "Downloading Boson ${VERSION#v}" download
	step "Checking the download (SHA-256)" verify
	step "Installing to $APP_DIR" place
	register
	done_line "Added Boson to your app menu"

	say ""
	printf '  %s%sBoson %s is installed.%s\n' "$OK" "$B" "${VERSION#v}" "$R"
	say ""
	say "  Open it from your app menu, or run: ${B}boson${R}"
	if ! $SYSTEM; then
		case ":$PATH:" in
		*":$BIN_DIR:"*) ;;
		*) note "($BIN_DIR isn't on your PATH yet; it usually is after you log in again.)" ;;
		esac
		note "It updates itself. To remove it: curl -fsSL https://get.boson.chat/app | sh -s -- --uninstall"
	else
		note "Installed for all users, so in-app updates need root: run this again to update."
	fi
	say ""

	if [ "$(id -u)" != 0 ] && $TTY && { [ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${DISPLAY:-}" ]; } && ! $YES; then
		if confirm "Open Boson now?"; then
			nohup "$APP_DIR/boson" >/dev/null 2>&1 &
			say ""
		fi
	fi
	exit 0
}

# ---- which one ----------------------------------------------------------------
banner
if [ -z "$BOSON_MODE" ]; then
	if $TTY; then
		menu "What would you like to do?" \
			"Install the Boson app|Chat from this computer: the desktop app, kept up to date" \
			"Self-host a Boson server|Run your own Boson network with Docker (a Linux server, as root)"
		say ""
		case "$CHOICE" in 1) BOSON_MODE=app ;; *) BOSON_MODE=server ;; esac
	else
		BOSON_MODE=server
	fi
fi
case "$BOSON_MODE" in
app) app ;;
server) server ;;
*) die "unknown mode: $BOSON_MODE" ;;
esac
