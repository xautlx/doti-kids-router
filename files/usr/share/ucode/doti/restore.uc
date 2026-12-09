// 卸载时撤掉一点守护加的设置，回到安装前的样子：只动自己加的节（名字带 doti）和接管过的家长 WiFi，
// 不整份覆盖配置，免得冲掉别的插件和用户自己的改动。
//   孩子网络：WiFi doti1–3_*、网络 doti1–3 和网桥 doti1–3_dev、地址分配 doti1–3、防火墙 doti1–3_*（区域、转发、规则）→ 删掉
//   家长 WiFi：新建的 doti0_* → 删掉；接管的（装之前就有、没密码，改了名）→ 改回原来的名字、去掉密码；
//     老版本装的没记原名（没有 orig-wifi.json）→ 名字留着，只去掉密码
//   网页服务：uhttpd 的 doti_pub、doti_admin（还有更老的 doti）→ 删掉
// 只认名字还是 DOTI-XXXX-ADMIN 的接管热点：装好后用户自己又改了名的不动
'use strict';

function shq(s) { return "'" + replace(s, "'", "'\\''") + "'"; }
export function isAdminSsid(s) { return !!match(s ?? '', /^DOTI-[0-9A-Z]{4}-ADMIN$/); };

// `uci show <配置>` → { 节名: { '.type': 类型, 选项: 值 } }（列表选项只留最后一个值，这里用不到）
export function parse(text, conf) {
	const o = {};
	for (let line in split(text ?? '', '\n')) {
		let m = match(line, /^([a-z_0-9]+)\.([^.=]+)=([A-Za-z_-]+)$/);
		if (m && m[1] == conf) { o[m[2]] = o[m[2]] ?? {}; o[m[2]]['.type'] = m[3]; continue; }
		m = match(line, /^([a-z_0-9]+)\.([^.=]+)\.([A-Za-z0-9_]+)=(.*)$/);
		if (!m || m[1] != conf) continue;
		let v = m[4];
		if (length(v) >= 2 && substr(v, 0, 1) == "'" && substr(v, -1) == "'") v = replace(substr(v, 1, length(v) - 2), "'\\''", "'");
		o[m[2]] = o[m[2]] ?? {};
		o[m[2]][m[3]] = v;
	}
	return o;
};

// show：{ wireless, network, dhcp, firewall, uhttpd } 各自 `uci show` 的输出；orig：安装时记下的 { 热点节名: 原来的名字 }。
// 回 { cmds: [uci 命令（不带 uci 前缀）], confs: [要 commit 的配置], wifi: [{ sec, ssid 改回的名字（空 = 没记原名，名字没改） }] }
export function plan(show, orig) {
	const cmds = [], confs = {}, wifi = [];
	const del = (conf, sec) => { push(cmds, 'delete ' + conf + '.' + sec); confs[conf] = true; };
	const w = parse(show?.wireless, 'wireless');
	for (let sec in sort(keys(w))) {
		const s = w[sec];
		if (s['.type'] != 'wifi-iface') continue;
		if (match(sec, /^doti[0-3]_/)) { del('wireless', sec); continue; }
		if (s.network != 'lan' || s.mode != 'ap' || !isAdminSsid(s.ssid)) continue;
		const o = type(orig) == 'object' && type(orig[sec]) == 'string' && orig[sec] != '' ? orig[sec] : '';
		if (o != '') push(cmds, 'set wireless.' + sec + '.ssid=' + shq(o));
		push(cmds, 'set wireless.' + sec + '.encryption=none');
		push(cmds, 'delete wireless.' + sec + '.key');
		confs.wireless = true;
		push(wifi, { sec, ssid: o });
	}
	const n = parse(show?.network, 'network');
	for (let sec in sort(keys(n))) if (match(sec, /^doti[1-3](_dev)?$/)) del('network', sec);
	const d = parse(show?.dhcp, 'dhcp');
	for (let sec in sort(keys(d))) if (match(sec, /^doti[1-3]$/)) del('dhcp', sec);
	const f = parse(show?.firewall, 'firewall');
	for (let sec in sort(keys(f))) if (match(sec, /^doti[1-3]_/)) del('firewall', sec);
	const u = parse(show?.uhttpd, 'uhttpd');
	for (let sec in sort(keys(u))) if (sec == 'doti' || sec == 'doti_pub' || sec == 'doti_admin') del('uhttpd', sec);
	return { cmds, confs: sort(keys(confs)), wifi };
};
