// 网口绑定（把主网络的网口划给某个孩子网络）的纯逻辑：读网络配置、算每个网口的序号、
// 绑定 / 改绑 / 解绑的校验和要执行的 uci 命令、全部还回主网络。不碰系统，配置和文件内容都由调用方传进来
'use strict';

// 网口名（eth1、lan3）、uci 节名（普通的名字，或匿名的 @device[0]）。方括号里不能再写 [，所以匿名节的 [N] 写在外面
const NAME = /^[A-Za-z][A-Za-z0-9_.-]{0,15}$/;
const SEC = /^@?[A-Za-z0-9_-]+(\[[0-9]+\])?$/;

const list = v => type(v) == 'array' ? v : v == null || v === '' ? [] : [v];
const byName = (a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0;
// 一行文本按制表符、空格切成几栏，去掉空的
const cells = l => { const o = []; for (let x in split(l, '\t')) for (let y in split(x, ' ')) if (y != '') push(o, y); return o; };

// 一行里拆出一个个值：uci show 对 list 选项有两种格式——旧版每个值一行（ports='lan1'），
// 新版（ImmortalWrt snapshot）一行写完（ports='lan1' 'lan2'），这里都拆成单个值；带引号的去掉引号、\' 转义的单引号还原
function valuesOf(v) {
	const o = [], n = length(v);
	let cur = '', inQ = false;
	for (let i = 0; i < n; i++) {
		const ch = substr(v, i, 1);
		if (inQ && ch == "'" && substr(v, i + 1, 1) == "\\") { cur += "'"; i += 3; continue; }   // '\'' 转义的单引号
		if (inQ && ch == "\\" && substr(v, i + 1, 1) == "'") { cur += "'"; i++; continue; }
		if (ch == "'") { inQ = !inQ; continue; }
		if (ch == ' ' && !inQ) { if (cur != '') push(o, cur); cur = ''; continue; }
		cur += ch;
	}
	if (cur != '') push(o, cur);
	return o;
}

// `uci show network` → { 节名: { '.type': 类型, 选项: 值 } }，列表选项（如 ports）是按出现顺序排的数组
export function parse(text) {
	const o = {};
	for (let line in split(text ?? '', '\n')) {
		let m = match(line, /^network\.([^.=]+)=([A-Za-z_-]+)$/);
		if (m) { o[m[1]] ??= {}; o[m[1]]['.type'] = m[2]; continue; }
		m = match(line, /^network\.([^.=]+)\.([A-Za-z0-9_]+)=(.*)$/);
		if (!m) continue;
		const s = o[m[1]] ??= {};
		for (let v in valuesOf(m[3])) {
			if (s[m[2]] == null) s[m[2]] = v;
			else if (type(s[m[2]]) == 'array') push(s[m[2]], v);
			else s[m[2]] = [s[m[2]], v];
		}
	}
	return o;
};

// 网口布局：主网络（network.lan 用的设备）里的口、各孩子网络网桥里的口，合成一张按序号排好的清单。
// show：`uci show network` 的输出；nets：nets.json（[{ key, net 接口名, dev 网桥名 }]）
// 回 { main: { name, sec, bridge, ports }, kids: { k1: { name, sec, bridge, ports } }, ports: [{ n, name, main, net }] }
//   main.bridge 为假：主网络不是网桥（单个网卡），没有能挪的口
//   ports 里每一项：n 序号；main 还在主网络里；net 绑在哪个孩子网络（没绑为 null）
export function layout(show, nets, supported) {
	const c = parse(show);
	const deviceSec = name => {
		for (let s in keys(c)) { const x = c[s]; if (x['.type'] == 'device' && x.name == name) return s; }
		return type(c[name]) == 'object' && c[name]['.type'] == 'device' ? name : null;
	};
	const portsOf = (sec, bridge) => bridge ? filter(list(c[sec].ports), p => type(p) == 'string' && match(p, NAME) && (!supported || supported(p))) : [];
	const lan = type(c.lan) == 'object' ? c.lan : {};
	const lanName = type(lan.device) == 'string' ? lan.device : split(trim(type(lan.ifname) == 'string' ? lan.ifname : ''), ' ')[0];
	const mainSec = lanName ? deviceSec(lanName) : null;
	const main = { name: lanName ?? '', sec: mainSec, bridge: false, ports: [] };
	main.bridge = mainSec != null && c[mainSec].type == 'bridge' && c[mainSec].vlan_filtering != '1';
	main.ports = portsOf(mainSec, main.bridge);
	const kids = {};
	for (let n in nets ?? []) {
		const iface = type(c[n.net]) == 'object' ? c[n.net] : {};
		const name = type(iface.device) == 'string' ? iface.device : n.dev ?? '';
		const sec = name ? deviceSec(name) : null;
		const bridge = sec != null && c[sec].type == 'bridge' && c[sec].vlan_filtering != '1';
		kids[n.key] = { name, sec, bridge, ports: portsOf(sec, bridge) };
	}
	// 所有口：主网络桥里的 + 孩子网络桥里的
	const all = [];
	for (let p in main.ports) push(all, { name: p, main: true, net: null });
	for (let k in sort(keys(kids))) for (let p in kids[k].ports) {
		let x = null;
		for (let y in all) if (y.name == p) x = y;
		if (!x) { x = { name: p, main: false, net: null }; push(all, x); }
		x.net = k;
	}
	// 序号：口名末尾的数字（lan3 → 3、eth2 → 2）；末尾没有数字（或是 0）、或两个口同号的，按口名排序依次给一个还没用到的号。
	// 网口名字不变，每个口的号就不变。清单最后按号从小到大排
	sort(all, byName);
	const used = {};
	for (let p in all) { const m = match(p.name, /([0-9]+)$/); p.n = m && +m[1] > 0 ? +m[1] : null; if (p.n != null && used[p.n]) p.n = null; if (p.n != null) used[p.n] = true; }
	let next = 1;
	for (let p in all) if (p.n == null) { while (used[next]) next++; p.n = next; used[next] = true; }
	sort(all, (a, b) => a.n - b.n);
	return { main, kids, ports: all };
};

const one = (lay, port) => { for (let p in lay.ports ?? []) if (p.name == port) return p; return null; };
const ok = lay => lay.main.bridge && match(lay.main.sec ?? '', SEC);

// 绑定计划：port 划给 net（孩子网络的 key）。回 [要执行的 uci 参数, 错误码]。
// 参数是数组（['add_list', 'network.br-lan.ports=lan3']），空数组表示已经是这样、不用改。
// 错误码：BAD_PORT 这个口不能划（不在清单里、主网络或那个孩子网络不是网桥）；LAST_LAN 主网络只剩这一个口
export function bind(lay, port, net) {
	if (!match(port ?? '', NAME) || type(lay?.kids) != 'object') return [null, 'BAD_PORT'];
	const p = one(lay, port), k = lay.kids[net];
	if (!p || !k) return [null, 'BAD_PORT'];
	if (p.net == net && !p.main) return [[], null];
	if (!ok(lay) || !k.bridge || !match(k.sec ?? '', SEC)) return [null, 'BAD_PORT'];
	if (p.main && length(lay.main.ports) <= 1) return [null, 'LAST_LAN'];
	const cmds = [];
	if (p.main) push(cmds, ['del_list', 'network.' + lay.main.sec + '.ports=' + port]);
	for (let j in sort(keys(lay.kids))) if (j != net && index(lay.kids[j].ports, port) >= 0) push(cmds, ['del_list', 'network.' + lay.kids[j].sec + '.ports=' + port]);
	push(cmds, ['add_list', 'network.' + lay.kids[net].sec + '.ports=' + port]);
	return [cmds, null];
};

// 解绑计划：从孩子网络的桥里拿掉，还回主网络的桥。这个口没绑着（或主网络不是网桥、还不回去）时只拿掉
export function unbind(lay, port) {
	if (!match(port ?? '', NAME) || type(lay?.kids) != 'object') return [null, 'BAD_PORT'];
	const p = one(lay, port);
	if (!p) return [null, 'BAD_PORT'];
	if (p.net != null && !ok(lay)) return [null, 'BAD_PORT'];
	const cmds = [];
	for (let j in sort(keys(lay.kids))) if (index(lay.kids[j].ports, port) >= 0) push(cmds, ['del_list', 'network.' + lay.kids[j].sec + '.ports=' + port]);
	if (!length(cmds)) return [[], null];
	if (ok(lay) && index(lay.main.ports, port) < 0) push(cmds, ['add_list', 'network.' + lay.main.sec + '.ports=' + port]);
	return [cmds, null];
};

// 第一版只支持独立以太网卡 / DSA 用户口。由调用方读取 sysfs，不靠名称或 LAN 口数猜能力。
export function physical(name, info) {
	if (!match(name ?? '', NAME) || index(name, '.') >= 0 || !info || trim(info.type ?? '') != '1') return false;
	if (info.wireless || info.bridge || info.bond || info.vlan) return false;
	return !!info.device || (trim(info.port ?? '') != '' && trim(info.switch ?? '') != '');
};

// 全部还回：卸载、解除绑定、清空重来时用。回 [要执行的 uci 参数, 一共几个口]
export function giveBack(lay) {
	const cmds = [];
	if (type(lay?.kids) != 'object') return [cmds, 0];
	for (let j in sort(keys(lay.kids))) for (let p in lay.kids[j].ports) {
		push(cmds, ['del_list', 'network.' + lay.kids[j].sec + '.ports=' + p]);
		if (ok(lay) && index(lay.main.ports, p) < 0) push(cmds, ['add_list', 'network.' + lay.main.sec + '.ports=' + p]);
	}
	return [cmds, length(cmds) ? length(filter(lay.ports, p => p.net != null)) : 0];
};

// 链路：carrier 文件的内容，'1' 插着线；'0' 或读不到（网口没启动）都算没插
export function linked(carrier) { return trim(carrier ?? '') == '1'; };

// 请求方挂在主网络桥的哪个口上（不让自己正用着的口被划走）：
// `/proc/net/arp` 里某个地址的 MAC（标志位带 0x2 才是学到的）→ `brctl showmacs <桥>` 里这个 MAC 在几号口 → 按端口号对出网口名
export function macOf(arp, ip) {
	if (!ip) return null;
	for (let l in split(arp ?? '', '\n')) {
		const f = cells(l);
		if (length(f) >= 4 && f[0] == ip && (hex(f[2]) ?? 0) & 2 && match(f[3], /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/i)) return lc(f[3]);
	}
	return null;
};
export function portOfMac(showmacs, mac, portNos) {
	if (!mac) return null;
	for (let l in split(showmacs ?? '', '\n')) {
		const f = cells(l);
		if (length(f) >= 3 && lc(f[1]) == lc(mac) && f[2] == 'no') return portNos[f[0]] ?? null;
	}
	return null;
};
// 网桥各成员的端口号（brif/<网口>/port_no 的内容是 0x1 这种十六进制）→ { 端口号: 网口名 }
export function portNos(names, portNo) {
	const o = {};
	for (let n in names ?? []) {
		const v = trim(portNo(n) ?? '');
		if (match(v, /^0x[0-9a-f]+$/i)) o['' + hex(v)] = n;
	}
	return o;
};
