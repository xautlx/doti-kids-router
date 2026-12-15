#!/bin/sh
# 一点守护安装脚本：判断系统 → 下载最新版对应格式的包（opkg 用 ipk，apk 用 apk）→ 安装
#   cd /tmp && wget -O install.sh https://gitee.com/xautlx/doti-kids-router/raw/main/install.sh && sh install.sh
#   出厂预装：DOTI_PREINSTALL=1 DOTI_ROOTPW=<出厂默认 root 密码> sh install.sh
LATEST='https://kids-router-api.doti.top/doti_rt?dl=latest'
REPO='xautlx/doti-kids-router'
MIRRORS="${DOTI_MIRRORS:-https://gitee.com/$REPO/releases/download
https://gh-proxy.com/https://github.com/$REPO/releases/download
https://ghproxy.net/https://github.com/$REPO/releases/download
https://github.com/$REPO/releases/download}"
TMP=/tmp/doti-install

OPKG_D=${DOTI_OPKG_D:-/etc/opkg}; APK_D=${DOTI_APK_D:-/etc/apk/repositories.d}   # 系统软件源配置目录（测试用）
ETCD=${DOTI_ETC:-/etc/doti}; SHARE=${DOTI_SHARE:-/usr/share/doti}; UPD_BIN=${DOTI_UPDATER:-/usr/sbin/doti-update}   # 测试用

say() { echo "[一点守护] $*"; }
# 装不上时匿名告诉服务器卡在哪一步：步骤、系统（名称、版本、架构、型号）、包管理器、剩余闪存和内存、原因分类、最后一行出错信息。
# 不带编号、MAC、IP 等任何身份；后台发、最多等 8 秒，发不出去不管
STEP=sys
WHY=""
cln() { tr -d '\r\n' | tr -c '0-9A-Za-z.,:()/_-' '_' | tr -s '_' | cut -c1-"$1"; }   # 只留查询串里安全的字符（空格等换成 _）
# 安装输出里认出常见原因：空间、缺包、网络、被系统杀掉（多半内存不够）、包里的脚本、签名。
# 先看输出里的字，最后才看退出码：opkg 装不上时退出码固定是 255，不是被杀（以前按「大于 128 就是被杀」判，缺依赖被说成内存不够，12-09 富士通 x86 连装三次）
why_of() {   # why_of 输出文件 [退出码]
	if grep -qiE 'no space left|only have [0-9]+kb|not enough space|disk full' "$1" 2>/dev/null; then echo nospace
	elif grep -qiE 'killed|out of memory|cannot allocate|segmentation' "$1" 2>/dev/null; then echo killed
	elif grep -qiE 'unable to select|no such package|unknown package|cannot find dependency|satisfy_dependencies|incompatible with the architectures|cannot install package' "$1" 2>/dev/null; then echo nopkg
	elif grep -qiE 'untrusted|signature|bad sig' "$1" 2>/dev/null; then echo trust
	elif grep -qiE '(pre|post)-install script|script returned|failed to execute' "$1" 2>/dev/null; then echo script
	elif grep -qiE 'network|failed to download|unable to fetch|temporary error|connection|resolve|timed out|wget returned|i/o error' "$1" 2>/dev/null; then echo net
	elif [ "${2:-0}" -gt 128 ] 2>/dev/null && [ "${2:-0}" -lt 255 ] 2>/dev/null; then echo killed   # 128 + 信号号：被信号杀掉
	else echo other; fi
}
# 联网安装：输出照常显示，同时留一份在 $TMP/out（装不上时认原因、取最后一行出错信息上报）；返回命令自己的退出码
run() { { "$@" 2>&1; echo $? > "$TMP/rc"; } | tee -a "$TMP/out"; return "$(cat "$TMP/rc" 2>/dev/null || echo 1)"; }
fail_report() {
	[ "${DOTI_NOREPORT:-}" = 1 ] && return 0
	os=$(echo "${v:-}" | tr -cd '0-9A-Za-z.-' | cut -c1-16)
	id=$(echo "${DISTRIB_ID:-}" | cln 16); ar=$(echo "${DISTRIB_ARCH:-}" | cln 32)
	bd=$(cat /tmp/sysinfo/board_name 2>/dev/null | cln 32)
	fk=$(df -k /overlay 2>/dev/null | awk 'NR==2 {print $4}'); mk=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
	er=""; [ -s "$TMP/out" ] && er=$(grep -iE '^ *(error|\* )|no space|unable to|killed|cannot|failed' "$TMP/out" | grep -viE '^WARNING|^[0-9]+ errors?;' | tail -1)
	# apk 缺包时出错行只有「unable to select packages:」，缺的包名在下面缩进的行里：换成包名（最多 4 个）
	case "$er" in *"unable to select packages"*)
		miss=$(awk '/unable to select packages/ { f = 1; next } /^[^ ]/ { f = 0 } f && /^  [^ ]/ { p = $0; sub(/^ +/, "", p); sub(/[ :].*/, "", p); print p }' "$TMP/out" | sort -u | head -4 | tr '\n' ',' | sed 's/,$//')
		[ -n "$miss" ] && er="unable to select: $miss" ;;
	# opkg 缺依赖时最后一行只是「Cannot install package 包名」，缺的在前面「cannot find dependency 依赖 for 包」里：换成依赖名（最多 4 个）
	*"Cannot install package"*)
		miss=$(grep -oiE 'cannot find dependency [^ ]+' "$TMP/out" | awk '{print $4}' | sort -u | head -4 | tr '\n' ',' | sed 's/,$//')
		[ -n "$miss" ] && er="cannot find dependency: $miss" ;;
	esac
	# 最后一次是从哪个源装的：国内镜像的主机名 / sys（系统的源）
	case "${IDX:-}" in http*) er="$er (src $(echo "$IDX" | sed -E 's#^https?://([^/]+).*#\1#'))" ;; sys) er="$er (src sys)" ;; esac
	er=$(printf '%s' "$er" | cln 120)
	( wget -q -T 8 -O /dev/null "${LATEST%latest}fail&s=$STEP&os=$os&pm=${PM:-}&id=$id&ar=$ar&bd=$bd&fk=${fk:-}&mk=${mk:-}&why=$WHY&er=$er" ) >/dev/null 2>&1 &
}
die() { echo "[一点守护] ✗ $*" >&2; fail_report; rm -rf "$TMP"; exit 1; }

# 升级程序（每日报到、在线升级）：主程序包里带着，装完主程序接着装（缺依赖时和主程序一样联网补；已装的同版本不动，旧的升级到包里这一版）。
# 装不上不算安装失败：管控程序照常工作、自己每天报到，之后每 6 小时在后台再试着补装
upd_step() {
	[ -n "${UDONE:-}" ] && [ -x "$UPD_BIN" ] && { say "  ✓ 升级程序已装好"; return 0; }
	if [ "$PM" = apk ]; then UF=$SHARE/doti-updater.apk; else UF=$SHARE/doti-updater.ipk; fi
	if [ -f "$UF" ]; then
		if [ -x "$UPD_BIN" ]; then say "  更新升级程序……"; else say "  安装升级程序（每日报到、在线升级）……"; fi
		cp "$UF" "$TMP/${UF##*/}" && inst "$TMP/${UF##*/}" >/dev/null 2>&1
	fi
	if [ -x "$UPD_BIN" ]; then say "  ✓ 升级程序已装好"; return 0; fi
	say "⚠ 升级程序没装上（常见原因：软件源连不上或空间不够）。一点守护照常工作，会自己每天报到，并在之后自动再试安装。"
	if [ "$PM" = apk ]; then say "  也可以手工补装：apk add --allow-untrusted $UF"
	else say "  也可以手工补装：opkg update && opkg install $UF"; fi
}

# 结尾说明：新装 / 更新 / 同版本检查；已绑定的只说设置和绑定都还在，没绑定的交代家长 WiFi 和临时 root 密码
done_msg() {   # done_msg 原来的版本（新装为空） 这次的版本
	bound=""; grep -q '"o"' "$ETCD/parents.json" 2>/dev/null && bound=1
	if [ -z "$1" ]; then say "✓ 安装完成（$2）${3:+，用时 $3 秒}"
	elif [ "$1" = "$2" ]; then say "✓ 已经是最新版 $2${3:+（用时 $3 秒）}${bound:+，设置和绑定都还在，照常使用即可}"
	else say "✓ 已更新到 $2（原来是 $1）${3:+，用时 $3 秒}${bound:+，设置和绑定都还在，照常使用即可}"; fi
	[ "$1" = "$2" ] && say "主程序未重装；如需修复程序文件，请使用不同版本的修复包，不要强制重装。"
	[ -n "$bound" ] && return 0
	code=$(sed -n 's/.*"code": *"\([0-9A-Z]*\)".*/\1/p' "$ETCD/identity.json" 2>/dev/null)
	say "1–2 分钟后会出现不用密码的 WiFi「DOTI-${code:-XXXX}-ADMIN」，手机连上它，打开微信小程序「一点守护」按提示绑定。"
	say "最省事：电脑浏览器打开路由器后台「服务 → 一点守护」，手机连上家长 WiFi、微信扫码绑定。"
	say "这个 WiFi 只开 30 分钟，超时后在后台这一页点「重新开放 30 分钟」，或断电重开路由器。"
	# 自己装的、root 没设密码（或已经被主程序设成临时默认密码）：交代家长 WiFi 开放期间的临时 root 密码
	pre=$(cat "$ETCD/preinstall" 2>/dev/null)
	if [ ${#pre} -lt 8 ]; then
		rh=$(awk -F: '$1 == "root" { print $2 }' "${DOTI_SHADOW:-/etc/shadow}" 2>/dev/null)
		if [ -z "$rh" ] || grep -q ' temp$' "$ETCD/rootpw" 2>/dev/null; then
			echo ""
			say "★ 注意：家长 WiFi 开放的这 30 分钟里，路由器后台（LuCI / SSH）的 root 临时加了默认密码 Passwd4Doti，"
			say "  家长 WiFi 关闭后恢复原样（空密码）；绑定后换成家长 WiFi 密码。"
			say "  想用自己的密码可以执行 passwd 修改，自己改过的我们不会动。"
		fi
	fi
}
# 安装：先不联网装（依赖系统都自带时最快）；缺必需的依赖（如 Kwrt 没有网页服务 uhttpd）再联网补。
# 门铃组件、验签组件、电脑版微信通道组件不是必需的，不在这里等：装完后在后台补装（dep-fix），不耽误绑定。
# 联网用临时配置（只对这次安装生效，不改系统的软件源），限时；只取要用的源（先只取 base），包不在里面再取全部。
# 系统源是官方下载站时，几个国内镜像同时测速、用最快的，都不通再用系统原来的源（官方源）；系统源是别的（ImmortalWrt 等自带国内源）直接用它。
# 不按地域判断：路由器不知道自己在哪，按实际连不连得上来选，海外用户镜像不通就自动退回官方源
# 国内镜像：清华（新版本全）、阿里云（还留着 22.03.x，清华等已经下架）、中科大、南京大学
MIRRORS_CN="${DOTI_MIRRORS_CN:-https://mirrors.tuna.tsinghua.edu.cn/openwrt https://mirrors.aliyun.com/openwrt https://mirrors.ustc.edu.cn/openwrt https://mirror.nju.edu.cn/openwrt}"
MIRROR=""
VIA=""
FEEDS=""
# 限时执行：软件源连不上时 opkg update / apk 可能卡很久
# 计时的子进程不接输出：不然它里面的 sleep 一直占着输出管道，用 | tee、ssh 远程执行时要多等完整个限时才返回
lim() { s=$1; shift; "$@" & p=$!; ( sleep "$s"; kill "$p" 2>/dev/null ) </dev/null >/dev/null 2>&1 & w=$!; wait "$p"; r=$?; kill "$w" 2>/dev/null; return $r; }
# 取软件列表（upd 限时秒数 命令…）：个别源取不到也算成功，只要取到了任何一份列表——
# 自己编译的固件（内核模块目录在公共源上没有）、加了第三方源的系统，update 会因为一两个源 404 返回失败，其实别的源都取到了，依赖照样装得上
upd() {
	lim "$@" > "$TMP/upd" 2>&1 && return 0
	grep -qE 'Updated list of available packages|[1-9][0-9]* distinct packages available' "$TMP/upd"
}
# 只留要的软件源（flt 要的源，空格分开，all = 全部；从标准输入读配置）：
# opkg 配置的 src 行按地址最后一段（base、packages）或名字后缀（openwrt_base 等）认，apk 每行一个地址（去掉末尾的 packages.adb 再看最后一段）；
# 目标平台的源（地址带 /targets/：core、kmods）不要；注释、option 等其他行照抄
flt() {
	awk -v w=" $1 " '
	function keep(name, url,  k) {
		if (w == " all ") return 1
		if (url ~ /\/targets\//) return 0
		sub(/\/packages\.adb$/, "", url); sub(/\/+$/, "", url)
		k = url; sub(/.*\//, "", k); if (index(w, " " k " ")) return 1
		k = name; sub(/.*_/, "", k); return name != "" && index(w, " " k " ") > 0
	}
	/^[ \t]*src/ { if (keep($2, $3)) print; next }
	/^[ \t]*[a-z]+:\/\// { if (keep("", $1)) print; next }
	{ print }'
}
# opkg 的临时配置（mkopkg 镜像地址或空 = 系统的源 要的源）：OPKG_CONF_DIR 让它不读系统的 /etc/opkg/*.conf，索引放临时目录；
# 按要的源过滤后一个源都不剩（源的名字、地址认不出来），就改用全部
mkopkg() {
	rm -rf "$TMP/feeds" "$TMP/lists"; mkdir -p "$TMP/feeds" "$TMP/lists"
	for f in "$OPKG_D"/*.conf; do
		[ -f "$f" ] || continue
		if [ -n "$1" ]; then sed "s#https*://downloads.openwrt.org#$1#" "$f"; else cat "$f"; fi | flt "$2" > "$TMP/feeds/${f##*/}"
	done
	if [ "$2" != all ] && ! cat "$TMP/feeds"/*.conf 2>/dev/null | grep -q '^[[:space:]]*src'; then mkopkg "$1" all; return; fi
	FEEDS=$2
	sed "s#^lists_dir .*#lists_dir ext $TMP/lists#" /etc/opkg.conf > "$TMP/opkg.conf" 2>/dev/null
	grep -q '^lists_dir' "$TMP/opkg.conf" || echo "lists_dir ext $TMP/lists" >> "$TMP/opkg.conf"
}
mo() { OPKG_CONF_DIR="$TMP/feeds" opkg -f "$TMP/opkg.conf" "$@"; }
# apk 的临时源列表（mkrepos 镜像地址或空 要的源），同上
mkrepos() {
	if [ -n "$1" ]; then cat "$APK_D"/*.list 2>/dev/null | sed "s#https*://downloads.openwrt.org#$1#"; else cat "$APK_D"/*.list 2>/dev/null; fi | flt "$2" > "$TMP/repos"
	if [ "$2" != all ] && ! grep -q '://' "$TMP/repos"; then mkrepos "$1" all; return; fi
	FEEDS=$2
}
# 系统的源是不是官方下载站（是才换国内镜像）
official() { if [ "$PM" = opkg ]; then cat "$OPKG_D"/*.conf; else cat "$APK_D"/*.list; fi 2>/dev/null | grep -q 'downloads.openwrt.org'; }
# 测速用的文件：官方源里 base 的索引（去掉 downloads.openwrt.org 的路径），只读第一个字节
probe_of() {
	if [ "$PM" = opkg ]; then cat "$OPKG_D"/*.conf 2>/dev/null | flt base | sed -n 's#^[[:space:]]*src[^ ]* [^ ]* https*://downloads.openwrt.org\([^ ]*\).*#\1/Packages.gz#p' | head -1
	else cat "$APK_D"/*.list 2>/dev/null | flt base | sed -n 's#^https*://downloads.openwrt.org\(.*\)#\1#p' | head -1; fi
}
name_of() { case "$1" in *tuna*) echo 清华;; *aliyun*) echo 阿里云;; *ustc*) echo 中科大;; *nju*) echo 南京大学;; *) echo "$1" | sed -E 's#^[a-z]+://([^/]+).*#\1#';; esac; }
# 测速：几个国内镜像同时读同一个小文件的头一个字节，最多等 4 秒；ORDER = 按先后回来的排好的镜像（没回来的不要，免得一个个等超时）。
# 一个都没回来（测速本身出问题）就照原来的顺序全试
pick() {
	ORDER=""; b=$(probe_of)
	[ -n "$b" ] || { ORDER=$MIRRORS_CN; return; }
	: > "$TMP/pick"; : > "$TMP/pickd"; k=0
	for m in $MIRRORS_CN; do
		k=$((k + 1))
		( c=$(wget -q -T 3 -O - "$m$b" 2>/dev/null | dd bs=1 count=1 2>/dev/null | wc -c | tr -d ' ')
		  [ "${c:-0}" -gt 0 ] && echo "$m" >> "$TMP/pick"; echo "$m" >> "$TMP/pickd" ) </dev/null >/dev/null 2>&1 &
	done
	i=0
	while [ ! -s "$TMP/pick" ] && [ "$(wc -l < "$TMP/pickd" | tr -d ' ')" -lt $k ] && [ $i -lt 4 ]; do sleep 1; i=$((i + 1)); done
	ORDER=$(cat "$TMP/pick" | tr '\n' ' ')
	if [ -n "$ORDER" ]; then say "  测速：$(name_of "${ORDER%% *}")镜像最快"; else ORDER=$MIRRORS_CN; fi
}
# 这次安装已经取好的索引：空 = 还没取，镜像地址，或 sys（系统的软件源）。后面的包（升级程序、网页服务）缺依赖时直接用，
# 不再重新取：慢机器上取一次索引要近一分钟
IDX=""
# 先不联网装：索引目录是空的临时配置，不联网，系统已有的官方源索引也不会被用来下载（那样在国内很慢）。
# 每个包都先这样试：依赖齐全时不用读整份索引（慢机器上读一遍要半分钟多）
off() {
	if [ ! -f "$TMP/off.conf" ]; then
		mkdir -p "$TMP/nolists"
		sed "s#^lists_dir .*#lists_dir ext $TMP/nolists#" /etc/opkg.conf > "$TMP/off.conf" 2>/dev/null
		grep -q '^lists_dir' "$TMP/off.conf" || echo "lists_dir ext $TMP/nolists" >> "$TMP/off.conf"
	fi
	opkg -f "$TMP/off.conf" "$@"
}
# 不联网装成没成：有的 opkg（Kwrt 25.12 带的 2025-11 版）缺依赖也返回成功、照样把包装上，只在输出里说找不到依赖，
# 所以先 --noaction 试一遍，输出里没有缺依赖才真装；缺依赖就直接联网补（不先装一个缺依赖的包）
offok() { off --noaction install "$1" > "$TMP/log" 2>&1 && ! grep -qiE 'cannot find dependency|cannot satisfy' "$TMP/log" &&
	off install "$1" > "$TMP/log" 2>&1 && ! grep -qiE 'cannot find dependency|cannot satisfy' "$TMP/log"; }
offline() {
	if [ "$PM" = opkg ]; then offok "$1" && { cat "$TMP/log"; return 0; }; return 1; fi
	apk add --allow-untrusted --no-network "$1" > "$TMP/log" 2>&1 && { grep -v "^WARNING: opening from cache" "$TMP/log"; return 0; }
}
# 准备一个源（prep 镜像地址或 sys 要的源）：临时配置、取索引；只给取索引限时（中断不伤系统），
# 真正安装不中途杀掉：慢机器（如 MT7620 上的 25.x）装包、跑安装后脚本要好几分钟，杀掉会留下装了一半的包
prep() {
	m=$1; t=180; [ "$m" = sys ] && { m=""; t=300; }
	IDX=""
	if [ "$PM" = opkg ]; then mkopkg "$m" "$2"; upd $t mo update || return 1
	else mkrepos "$m" "$2"; [ -s "$TMP/repos" ] || return 1; upd $t apk update --allow-untrusted --repositories-file "$TMP/repos" || return 1; fi
	IDX=$1
}
pmi() { if [ "$PM" = opkg ]; then run mo install "$1"; else run apk add --allow-untrusted --repositories-file "$TMP/repos" "$1"; fi; }
# 用已经取好的索引装；常用的源（base）里没有这个包就改取这个源的全部再装一次
try() {
	pmi "$1" && return 0
	[ "$FEEDS" = all ] && return 1
	[ "$(why_of "$TMP/out")" = nopkg ] || return 1
	say "  常用的软件源里没有，改取全部软件源……"
	prep "$IDX" all && pmi "$1"
}
# inst 包文件或包名：装一个包（主程序、升级程序、网页服务共用）。返回 0 装上；2 = 软件源都连不上；别的 = 装不上
inst() {
	offline "$1" && return 0
	if [ -n "$IDX" ]; then try "$1"; return; fi
	if official; then say "  系统缺少组件，联网补装（一般 30 秒到 1 分钟）……"; pick; list="$ORDER sys"
	else say "  系统缺少组件，联网补装（用系统的软件源，一般 30 秒到 1 分钟）……"; list=sys; fi
	got=""; rc=1
	# 变量名别用 s、p、w、r、m：lim、prep 里用着（sh 的变量都是全局的）
	for src in $list; do
		[ "$src" = sys ] && [ "$list" != sys ] && say "  国内镜像没装上，改用系统的软件源……"
		[ "$src" = sys ] || say "  从$(name_of "$src")镜像读取软件列表……"
		prep "$src" base || continue
		got=1
		if try "$1"; then [ "$src" = sys ] || { VIA=mirror; MIRROR=$src; }; return 0; else rc=$?; fi
	done
	[ -n "$got" ] && return "$rc"
	return 2
}
# 同版本仅检查组件，不声称已经覆盖修复了程序文件。
inst_main() {   # 原版本 目标版本 包文件
	if [ "$1" = "$2" ]; then
		say "主程序已经是 $2，保留现有程序和配置，只检查组件。"
		return 0
	fi
	inst "$3"
}
# 各 wifi-device 的 type 去重、逗号分隔（mac80211 = 开源驱动）
wdrv_of() { uci -q show wireless 2>/dev/null | sed -nE "s/^wireless\.[^.]+\.type='?([^']*)'?$/\1/p" | sort -u | tr '\n' ',' | sed 's/,$//'; }
# 这次安装的情况，主程序报到时带上（云端看装得顺不顺）：开始时就写一份「进行中」（st=run），装到一半被中止的能看出来；
# 装好后改成 st=ok：什么时候装好、总共几秒（dur）、几秒后可以去绑定（t1）、依赖从哪补装（mirror 国内镜像 / sys 系统的源 / 空 = 没联网）、无线驱动。
# 后台补装（dep-fix）把可选组件都补齐后再加上 t2（从开始到都补齐的秒数）
# 用时按开机以来的秒数算（/proc/uptime）：刚刷完机还没对时，装到一半时钟一跳，用 date 相减会多出好几天（12-09 K2P 25.12 实测报 383215 秒）
up() { if [ -r "${DOTI_UPTIME:-/proc/uptime}" ]; then cut -d. -f1 "${DOTI_UPTIME:-/proc/uptime}"; else date +%s; fi; }
el() { echo $(( $(up) - ${UP0:-$(up)} )); }
note_start() {   # note_start 版本
	mkdir -p "$ETCD" && printf '{"st":"run","at":%s,"ver":"%s","pm":"%s","wdrv":"%s"}\n' "$START" "$1" "$PM" "$WDRV" > "$ETCD/install.json"
}
inst_note() {   # inst_note 版本
	via=""; [ "$VIA" = mirror ] && via=mirror; [ -z "$via" ] && [ "$IDX" = sys ] && via=sys
	t=$(date +%s); d=$(el)
	# up：装好时开机以来的秒数，后台补装算 t2 用（同一次开机内不受对时影响）
	mkdir -p "$ETCD" && printf '{"st":"ok","at":%s,"dur":%s,"t1":%s,"ver":"%s","pm":"%s","via":"%s","wdrv":"%s","up":%s}\n' \
		"$t" "$d" "${T1:-$d}" "$1" "$PM" "$via" "$WDRV" "$(up)" > "$ETCD/install.json"
}
# 网页服务 uhttpd 是必需的（小程序在家绑定、在家管理靠它）：有的 opkg（如 Kwrt 带的）缺依赖也照样报装好，装完再看一眼，缺就单独补装一次，
# 补装上后配好一点守护的两个实例。还是没有不算安装失败（服务起来后自检会发现，在后台自动再补），说清楚影响
deps_step() {
	ub=${DOTI_UHTTPD_BIN:-/usr/sbin/uhttpd}
	[ -x "$ub" ] && return 0
	say "  网页服务（uhttpd）没装上，再装一次……"
	if inst uhttpd >/dev/null 2>&1 && [ -x "$ub" ]; then
		DOTI_INSTALL_TMP=/nonexistent "${DOTI_DEP_FIX:-/usr/libexec/doti/dep-fix}" --out "$TMP/depfix.json" web >/dev/null 2>&1
		say "  ✓ 已装好"; return 0
	fi
	say "  还是没装上：小程序在家管理暂时用不了；路由器之后会在后台自动再补装"
	return 1
}
udp_ok() { [ -f "${DOTI_SYSROOT:-}/usr/lib/ucode/socket.so" ] || { [ -f "${DOTI_SYSROOT:-}/usr/lib/lua/nixio.so" ] && [ -x "${DOTI_SYSROOT:-}/usr/bin/lua" ]; }; }
# 不是必需的组件装好后在后台补装（dep-fix），不用等：门铃组件（远程操作即时送达，没有它走兜底同步、最长 30 分钟）、
# 验签组件 usign（没有它升级程序用自带的验签）、电脑版微信的 UDP 通道组件。补装结果主程序会读走，补不上由运行自检接着定时补
bg_fix() {
	l=""; nm=""
	# 门铃组件照常补装；装不上时有系统自带的 nc，主程序用自带的客户端兜底
	[ -x "${DOTI_MQTT_BIN:-/usr/bin/mosquitto_sub}" ] || { l="$l mqtt"; nm="${nm}、门铃组件"; }
	[ -x "${DOTI_USIGN_BIN:-/usr/bin/usign}" ] || { l="$l usign"; nm="${nm}、验签组件"; }
	udp_ok || { l="$l udp"; nm="${nm}、电脑版微信通道组件"; }
	# 本来就都有：可选组件补齐的时间就是装好的时间
	if [ -z "$l" ]; then
		f="$ETCD/install.json"
		[ -f "$f" ] && ! grep -q '"t2"' "$f" && sed "s/}[[:space:]]*\$/,\"t2\":$(el)}/" "$f" > "$f.tmp" && mv "$f.tmp" "$f"
		return 0
	fi
	mkdir -p "${DOTI_RUN:-/tmp/doti}"
	# 不受 SSH 断开影响：先忽略挂断信号再启动（忽略的信号 exec 后照样忽略）
	( trap '' HUP; exec "${DOTI_DEP_FIX:-/usr/libexec/doti/dep-fix}" --out "${DOTI_RUN:-/tmp/doti}/depfix-done.json" --note "$ETCD/install.json" $l ) </dev/null >/dev/null 2>&1 &
	if grep -q '"o"' "$ETCD/parents.json" 2>/dev/null; then say "${nm#、}正在后台补装，一般几分钟内装好，不影响使用。"
	else say "${nm#、}正在后台补装，不用等，现在就可以去绑定。"; fi
	say "  补装情况可以在路由器后台「服务 → 一点守护」里看。"
}
# 只要函数（测试用）
[ "${DOTI_INSTALL_LIB:-}" = 1 ] && return 0 2>/dev/null

# 1 系统
[ "$(id -u)" = 0 ] || die "请用 root 账号执行"
[ -r /etc/openwrt_release ] || die "这台路由器不是 OpenWrt 系统，要先刷官方 OpenWrt（22.03 及以上），见 https://doti.top/quick-start.html"
. /etc/openwrt_release
v="$DISTRIB_RELEASE"; maj=${v%%.*}; rest=${v#*.}; min=${rest%%.*}
case "$maj$min" in
*[!0-9]*|"") say "系统版本：$v" ;;
*) if [ "$maj" -lt 22 ] || { [ "$maj" -eq 22 ] && [ "$min" -lt 3 ]; }; then
	die "需要 OpenWrt 22.03 及以上，这台是 $v。请先刷新版本的官方 OpenWrt，见 https://doti.top/quick-start.html"
   fi
   say "系统版本：OpenWrt $v" ;;
esac
if command -v opkg >/dev/null 2>&1; then PM=opkg
elif command -v apk >/dev/null 2>&1; then PM=apk
else die "没找到软件包管理器（opkg 或 apk），这个系统装不了"; fi
nft -v >/dev/null 2>&1 || command -v fw4 >/dev/null 2>&1 || die "这个系统没有 firewall4（nftables），一点守护需要官方 OpenWrt 22.03 及以上"
free=$(df -k /overlay 2>/dev/null | awk 'NR==2 {print $4}')
[ -n "$free" ] && [ "$free" -lt 800 ] && die "路由器剩余空间只有 ${free}KB，至少要 800KB（一点守护和之后在后台补装的门铃组件等）。有的固件自带软件很多、把空间占满了（如 16MB 闪存的路由器刷 Kwrt），可以换成官方 OpenWrt 等精简一些的固件，或卸掉不用的软件包再试"

# 无线驱动：一点守护靠开源无线驱动（mac80211）管 WiFi；联发科闭源驱动（mtwifi 等，常见于 mt798x 民间固件）的 WiFi 功能用不了。
# 只提示、照样装（屏蔽名单等其他功能也许能用；装上后自检会报给我们，看要不要支持）
START=$(date +%s); UP0=$(up)
WDRV=$(wdrv_of)
case ",$WDRV," in
,,|,mac80211,) ;;
*) say "★ 注意：这台路由器的无线驱动是 $WDRV，不是开源驱动 mac80211（常见于联发科 mt798x 的闭源驱动固件）。"
   say "  一点守护的家长 WiFi、孩子 WiFi 可能起不来，手机连不上就没法绑定。建议换用开源驱动的固件（如官方 OpenWrt / ImmortalWrt，型号选带 ubootmod 的）。"
   say "  这次照样安装，10 秒后开始……"
   sleep "${DOTI_WARN_WAIT:-10}" ;;
esac

say "大约需要 20 秒到 1 分钟（缺组件要联网补装时会久一些），请不要关闭这个窗口"

# 2 最新版本号：从首次安装地址的跳转里读出来。这也是第一次联网，顺便看网络通没通：
# 刚开机时网络和防火墙还在初始化，连不上就每 5 秒再试，最多等到开机 2 分半；之后再连不上试 3 次
STEP=tag
rm -rf "$TMP"; mkdir -p "$TMP"; cd "$TMP" || die "建不了临时目录 $TMP"
tag="${DOTI_TAG:-}"   # DOTI_TAG、DOTI_MIRRORS 测试用
i=0; waited=""
while [ -z "$tag" ]; do
	tag=$(wget -T 15 -O /dev/null "$LATEST" 2>&1 | sed -n 's#.*/releases/download/\(v[0-9][0-9.]*\)/.*#\1#p' | head -1)
	[ -n "$tag" ] && break
	if [ "$(cut -d. -f1 /proc/uptime)" -lt 150 ]; then
		[ -n "$waited" ] || say "路由器刚开机，网络还没准备好，稍等……"; waited=1
	else
		i=$((i + 1)); [ $i -ge 3 ] && break
	fi
	sleep 5
done
[ -n "$tag" ] || die "连不上一点守护的服务器，查不到最新版本。请检查路由器能不能上网，稍后再试"
ver=${tag#v}
if [ "$PM" = apk ]; then FILE="doti-kids-router-$ver-r1.apk"; else FILE="doti-kids-router_$ver-1_all.ipk"; fi
say "最新版本：$ver（$FILE）"

# 3 下载：几个下载源轮流试，大小对得上 SHA256SUMS 才算
STEP=download
say "[1/3] 下载一点守护……"
get() {   # get 文件名 → 成功返回 0
	for m in $MIRRORS; do
		for i in 1 2; do
			rm -f "$1"
			wget -T 60 -O "$1" "$m/$tag/$1" >/dev/null 2>&1 && [ -s "$1" ] && return 0
			sleep 3
		done
	done
	return 1
}
get SHA256SUMS || die "下载失败：几个下载源都连不上。请检查路由器能不能上网，稍后再试"
want=$(awk -v f="$FILE" '$2 == f {print $1}' SHA256SUMS)
[ -n "$want" ] || die "这个版本还没有 $PM 用的安装包，请稍后再试"
ok=""
for m in 1 2; do
	get "$FILE" || break
	[ "$(sha256sum "$FILE" | cut -d' ' -f1)" = "$want" ] && { ok=1; break; }
	say "下载的文件校验不对，重新下载……"
done
[ -n "$ok" ] || die "下载失败或文件校验不对，请稍后再试"
# 升级程序单独的包（Release 里和主程序一起发）：先装它。下不到不要紧，主程序包里也带着一份，装完主程序再装
if [ "$PM" = apk ]; then UFILE=$(awk '$2 ~ /^doti-kids-router-updater-.*-r1\.apk$/ {print $2}' SHA256SUMS | head -1)
else UFILE=$(awk '$2 ~ /^doti-kids-router-updater_.*_all\.ipk$/ {print $2}' SHA256SUMS | head -1); fi
if [ -n "$UFILE" ]; then
	uw=$(awk -v f="$UFILE" '$2 == f {print $1}' SHA256SUMS)
	{ get "$UFILE" && [ "$(sha256sum "$UFILE" | cut -d' ' -f1)" = "$uw" ]; } || { rm -f "$UFILE"; UFILE=""; }
fi

# 5 安装
# 1.2.0 以前的包叫 doti、doti-updater：先卸掉旧包再装（设置、绑定在 /etc/doti，不在包里，卸载不删）
prev=$(cat "$SHARE/version" 2>/dev/null)   # 原来装着的版本（新装为空；旧包名的也有这个文件）
old=""
if [ "$PM" = apk ]; then for p in doti-updater doti; do apk info -e "$p" >/dev/null 2>&1 && old="$old $p"; done
else for p in doti-updater doti; do opkg status "$p" 2>/dev/null | grep -q '^Status:.* installed' && old="$old $p"; done; fi
if [ -n "$old" ]; then
	say "换成新的软件包名，先卸掉旧包（设置和绑定保留）：$old"
	if [ "$PM" = apk ]; then apk del $old >/dev/null 2>&1; else opkg remove $old >/dev/null 2>&1; fi
fi
# 预装（出厂时我们自己装）：DOTI_PREINSTALL=1 先放预装标记，第一次安装就按预装处理——主 LAN 换成 10.x 网段；
# 再给 DOTI_ROOTPW（出厂默认 root 密码，8 位以上）时写进标记（只有 root 能读），没人绑定时 root 用它，绑定后换成家长 WiFi 密码。
# 标记只让本机更严，不带任何服务期等权益（权益只认云端登记）
if [ "${DOTI_PREINSTALL:-}" = 1 ]; then
	mkdir -p /etc/doti && (umask 077; printf '%s\n' "${DOTI_ROOTPW:-}" > /etc/doti/preinstall) && chmod 600 /etc/doti/preinstall && say "预装模式：已放预装标记"
fi
say "[2/3] 安装一点守护和升级程序……"
note_start "$ver"
# 升级程序先装（依赖都是系统基本都带的，几秒就好）：后面主程序要是装不上，升级程序已经在了。装不上不算失败，主程序装完再从包里装一次
STEP=updater
UDONE=""
if [ -n "$UFILE" ]; then
	inst "$TMP/$UFILE" > "$TMP/uout" 2>&1; r=$?
	grep '^\[一点守护\]' "$TMP/uout"   # 只显示我们自己的提示（联网补装、测速），包管理器的输出不显示
	[ $r = 0 ] && UDONE=1
	[ $r = 2 ] && STEP=feeds && die "软件源连不上：国内镜像和系统的软件源都连不上，请检查路由器能不能上网，稍后再试"
fi
STEP=install
: > "$TMP/out"   # 装不上时按主程序这次的输出认原因
inst_main "$prev" "$ver" "$TMP/$FILE"; r=$?
[ $r = 2 ] && STEP=feeds && die "软件源连不上：国内镜像和系统的软件源都连不上，请检查路由器能不能上网，稍后再试"
if [ $r != 0 ]; then
	WHY=$(why_of "$TMP/out" $r)
	case "$WHY" in
	nospace) die "安装失败：路由器空间不够（最低 16MB 闪存、64MB 内存）。可以先卸掉不用的软件包再试" ;;
	killed) die "安装失败：安装过程被系统中止，多半是内存不够（最低 64MB 内存）。可以重启路由器后马上再试一次" ;;
	nopkg) die "安装失败：这台路由器的软件源里找不到需要的组件（上面的出错信息里有组件名）。请把上面的出错信息发给客服（小程序「一点守护」→「联系客服」）" ;;
	net) die "安装失败：下载依赖时网络中断了，请检查路由器能不能上网，稍后再试" ;;
	*) die "安装失败：常见原因是这台路由器的软件源里缺需要的组件，或空间不够（最低 16MB 闪存、64MB 内存，这样的路由器暂不支持）。请把上面的出错信息发给客服（小程序「一点守护」→「联系客服」）" ;;
	esac
fi
say "[3/3] 检查组件、启动服务……"
deps_step
T1=$(el)
upd_step
rm -rf "$TMP"
if [ "$VIA" = mirror ]; then
	say "这次是用国内镜像（$MIRROR）补装的组件，系统的软件源没改。平时也想用国内镜像的话，可以运行："
	if [ "$PM" = apk ]; then say "  sed -i 's#https*://downloads.openwrt.org#$MIRROR#' /etc/apk/repositories.d/distfeeds.list"
	else say "  sed -i 's#https*://downloads.openwrt.org#$MIRROR#' /etc/opkg/distfeeds.conf"; fi
fi
inst_note "$ver"
done_msg "$prev" "$ver" "$(el)"
bg_fix
