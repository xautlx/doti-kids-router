// 孩子 WiFi 和家长 WiFi
'use strict';
import * as fs from 'fs';

// 跑命令：调用方可以换成带钩子的版本（管控主进程传 doti.sys 的 shRaw，记「在做哪一步」和错误输出），没换就直接跑
let runner = null;
export function useSh(f) { runner = f; };
function sh(cmd) {
	if (runner) return runner(cmd);
	const p = fs.popen(cmd, 'r');
	if (!p) return '';
	const s = p.read('all');
	p.close();
	return s ?? '';
}

export function bins() {
	return { uci: getenv('DOTI_UCI') || 'uci', ubus: getenv('DOTI_UBUS') || 'ubus', wifi: getenv('DOTI_WIFI') || 'wifi' };
};
// 没认领时家长 WiFi 用固定临时名，第一次设密码时改成带编号的名字
export function adminSsid(code) { return 'DOTI-' + code + '-ADMIN'; };
// 孩子 WiFi 名：DOTI-<编号>-0<N>（k1 → 01）
export function kidSsid(code, key) { return 'DOTI-' + code + '-0' + substr(key, 1); };
export function shq(s) { return "'" + replace(s, "'", "'\\''") + "'"; };
export function kidNet(key) { return 'doti' + substr(key, 1); };

// `uci show wireless` → { 节名: { 选项: 值 } }
export function parseShow(text) {
	const o = {};
	for (let line in split(text ?? '', '\n')) {
		const m = match(line, /^wireless\.([^.=]+)\.([A-Za-z0-9_]+)=(.*)$/);
		if (!m) continue;
		let v = m[3];
		if (length(v) >= 2 && substr(v, 0, 1) == "'" && substr(v, -1) == "'") v = replace(substr(v, 1, length(v) - 2), "'\\''", "'");
		if (!o[m[1]]) o[m[1]] = {};
		o[m[1]][m[2]] = v;
	}
	return o;
};

function iface(o, k) {
	const s = o[k];
	return { sec: k, ssid: s.ssid ?? '', key: s.key ?? '', enc: s.encryption ?? '', mode: s.mode ?? '', disabled: s.disabled ?? '0', device: s.device ?? '' };
}
function isOpen(f) { return f.enc == '' || f.enc == 'none'; }

// 某个网络的热点
export function ifacesOf(o, net) {
	return map(filter(sort(keys(o)), k => o[k].network == net), k => iface(o, k));
};

// 主网络上的热点，标出哪个是我们的家长 WiFi
export function parentIfaces(o, code) {
	return map(filter(ifacesOf(o, 'lan'), f => f.mode == 'ap'), f => ({ ...f, ours: f.ssid == adminSsid(code) }));
};

// 设家长密码的目标
export function parentTargets(o, code) {
	const all = parentIfaces(o, code);
	if (!length(filter(all, f => f.ours))) return [];
	return filter(all, f => f.ours || isOpen(f));
};

// 有没有能建家长 WiFi 的射频：配置里的射频（带 type 的节、被热点引用的 device，没写 device 的 AP 热点也算一块）里有不是 6GHz 的（6GHz 不建热点）。
// 一个都没有（x86 软路由不带无线、只有 6GHz）：绑定、首次设置不设家长 WiFi，照常进行（家长用电脑网线或主网络上别的 WiFi 管理）
export function usableRadio(o) {
	const r = {};
	for (let k, s in o) { if (s.type != null) r[k] = true; if (s.device) r[s.device] = true; else if (s.mode == 'ap') r['@' + k] = true; }
	return length(filter(keys(r), k => o[k]?.band != '6g')) > 0;
};

// 这些热点所在、被关掉的射频（6GHz 不建热点，不算）
export function radiosOff(o, ifs) {
	const out = [];
	for (let f in ifs) {
		const r = f.device;
		if (r && o[r]?.disabled == '1' && o[r]?.band != '6g' && index(out, r) < 0) push(out, r);
	}
	return out;
};

// 打开射频（和安装时一样）：没写国家码的补 CN，5GHz 用着 36–64 信道的改 149（较老的系统误报雷达时 5GHz 起不来）；
// 同一射频上别的没密码的热点先关掉，免得跟着发出来
export function cmdsRadioOn(o, radios, code) {
	const out = [];
	for (let r in radios) {
		push(out, 'set wireless.' + r + '.disabled=0');
		if (!o[r]?.country) {
			push(out, 'set wireless.' + r + '.country=CN');
			if (o[r]?.band == '5g' && index(['36', '40', '44', '48', '52', '56', '60', '64'], o[r]?.channel ?? '') >= 0) push(out, 'set wireless.' + r + '.channel=149');
		}
		for (let k in sort(keys(o))) {
			const s = o[k];
			if (s.device == r && s.mode == 'ap' && s.ssid != adminSsid(code) && s.disabled != '1' && index(['', 'none'], s.encryption ?? '') >= 0)
				push(out, 'set wireless.' + k + '.disabled=1');
		}
	}
	return out;
};

// 主网络上开着的热点都有密码
export function parentHasPassword(o, code) {
	return !length(filter(parentIfaces(o, code), f => f.disabled != '1' && isOpen(f)));
};

// `ubus call network.wireless status` → { k1: 开着吗 }
export function actualOn(text, ks) {
	let st = null;
	try { st = json(text); } catch (e) { return null; }
	if (type(st) != 'object') return null;
	const out = {};
	for (let k in ks) out[k] = false;
	for (let radio in keys(st))
		for (let i in st[radio]?.interfaces ?? [])
			for (let k in ks)
				if (index(i?.section ?? '', kidNet(k) + '_') == 0 && i?.ifname) out[k] = true;
	return out;
};

export function validPassword(pw) { return type(pw) == 'string' && !!match(pw, /^[ -~]{8,63}$/); };

export function randDigits(n) {
	const f = fs.open('/dev/urandom', 'r');
	const b = f.read(n);
	f.close();
	let s = '';
	for (let i = 0; i < n; i++) s += chr(48 + ord(b, i) % 10);
	return s;
};

export function cmdsDisabled(ifs, on) {
	return map(filter(ifs, f => f.disabled != (on ? '0' : '1')), f => 'set wireless.' + f.sec + '.disabled=' + (on ? '0' : '1'));
};

// 家长网络开关：显式意图优先；旧版本未记意图时兼容无线配置，无无线默认启用。
export function enabledOf(key, off, ifs) {
	if (type(off?.[key]) == 'bool') return !off[key];
	return !length(ifs ?? []) || length(filter(ifs, f => f.disabled != '1')) > 0;
};
export function cmdsKey(ifs, pw) {
	const out = [];
	for (let f in ifs) {
		if (isOpen(f)) push(out, 'set wireless.' + f.sec + '.encryption=psk2');
		push(out, 'set wireless.' + f.sec + '.key=' + shq(pw));
	}
	return out;
};
// 设家长密码：家长 WiFi 一开始就叫 DOTI-XXXX-ADMIN（不加密），首次设密码只加密码、不改名——
// 手机看到同名网络从不加密变成加密，会当成新网络弹出输密码框（华为、iPhone 都这样），不用先忘记网络
export function cmdsParent(ifs, pw, code) { return cmdsKey(ifs, pw); };

// ---------- 读写 ----------
export function load(b) { return parseShow(sh(b.uci + ' show wireless 2>/dev/null')); };
export function state(b, ks) { return actualOn(sh(b.ubus + ' call network.wireless status 2>/dev/null'), ks); };

// 执行 uci 命令、提交，后台 2 秒后重载 WiFi
export function apply(b, cmds) {
	if (!length(cmds)) return false;
	for (let c in cmds) if (system(b.uci + ' ' + c) != 0) return false;
	if (system(b.uci + ' commit wireless') != 0) return false;
	system('(sleep 2; ' + b.wifi + ' reload) >/dev/null 2>&1 &');
	return true;
};
