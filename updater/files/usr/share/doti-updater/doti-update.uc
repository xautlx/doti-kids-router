// 一点守护升级程序
//   doti-update daemon | checkin | install | selftest | version
'use strict';
import * as fs from 'fs';

const VERSION = '2.3.2';
const PKG = 'doti-kids-router', UPKG = 'doti-kids-router-updater';
const cfg = {
	dir: getenv('DOTI_UPD_DIR') || '/etc/doti-updater',
	share: getenv('DOTI_UPD_SHARE') || '/usr/share/doti-updater',
	etc: getenv('DOTI_ETC') || '/etc/doti',
	run: getenv('DOTI_RUN') || '/tmp/doti',
	tmp: getenv('DOTI_UPD_TMP') || '/tmp',
	fetch: getenv('DOTI_FETCH') || 'uclient-fetch',
	opkg: getenv('DOTI_OPKG') || 'opkg',
	apk: getenv('DOTI_APK') || 'apk',
	pm: getenv('DOTI_PM'),
	usign: getenv('DOTI_USIGN') || 'usign',
	ucode: getenv('DOTI_UCODE') || 'ucode',
	ubus: getenv('DOTI_UBUS') || 'ubus',
	main: getenv('DOTI_MAIN') || '/usr/sbin/doti',
	initd: getenv('DOTI_INITD') || '/etc/init.d/doti',
	nft: getenv('DOTI_NFT') || 'nft',
	overlay: getenv('DOTI_OVERLAY') || '/overlay',
	sys: getenv('DOTI_SYSROOT') || '',
	wait: +(getenv('DOTI_UPD_WAIT') || 600),
	step: +(getenv('DOTI_UPD_STEP') || 5000)
};
const F = n => cfg.dir + '/' + n;
const RETRY = [300, 900, 2700], CLOCK_FIX = 120, LOCK_STALE = 1800;
// 下载源
const REPO = 'xautlx/doti-kids-router';
const MIRRORS = [
	'https://gitee.com/' + REPO + '/releases/download/{tag}/{file}',
	'https://gh-proxy.com/https://github.com/' + REPO + '/releases/download/{tag}/{file}',
	'https://ghproxy.net/https://github.com/' + REPO + '/releases/download/{tag}/{file}',
	'https://github.com/' + REPO + '/releases/download/{tag}/{file}',
	'https://ghfast.top/https://github.com/' + REPO + '/releases/download/{tag}/{file}'
];
// 下载失败后的重试间隔
const DL_RETRY = [1800, 3600];

// ---------- 小工具 ----------
function now() { return getenv('DOTI_NOW') ? +getenv('DOTI_NOW') : time(); }
function shq(s) { return "'" + replace('' + s, "'", "'\\''") + "'"; }
// 日志分级（系统日志优先级，logread 里每行带级别）：logDebug 判断过程、「为什么没做」（平时不输出）/ log 正常动作（info）/
// logWarn 不正常但能自己恢复 / logErr 出错、失败。warn、error 始终输出；debug 要打开：环境变量 DOTI_LOG_LEVEL=debug（测试），
// 或 echo debug > /etc/doti/loglevel（排查，24 小时后自动不算，忘了删也不会一直刷）。哪里有问题、怀疑哪里就在哪里加，查完不删
function logAt(pri, msg) {
	system('logger -p user.' + pri + ' -t doti-update ' + shq(msg) + ' 2>/dev/null');
	if (getenv('DOTI_UPD_LOG')) { const f = fs.open(getenv('DOTI_UPD_LOG'), 'a'); if (f) { f.write(msg + '\n'); f.close(); } }
}
function log(msg) { logAt('notice', msg); }
function logWarn(msg) { logAt('warning', msg); }
function logErr(msg) { logAt('err', msg); }
function debugOn() {
	if (getenv('DOTI_LOG_LEVEL')) return getenv('DOTI_LOG_LEVEL') == 'debug';
	const f = cfg.etc + '/loglevel', s = fs.stat(f);
	return !!s && time() - s.mtime < 86400 && trim(fs.readfile(f) ?? '') == 'debug';
}
function logDebug(msg) { if (debugOn()) logAt('debug', '[调试] ' + msg); }
function sh(cmd) { const p = fs.popen(cmd, 'r'); if (!p) return ''; const s = p.read('all'); p.close(); return trim(s ?? ''); }
function uptime() { const u = fs.readfile(getenv('DOTI_UPTIME') || '/proc/uptime'); return u != null ? +split(u, ' ')[0] : 0; }
// 外部命令限总时长：超时先 TERM、5 秒后 KILL，退出码 143 / 137（timedOut）。看着的计时进程命令结束时一起收掉，不留睡着的进程。
// 命令自己的标准错误由调用方重定向，外层 sh 的作业提示（Terminated）丢掉
function limited(cmd, secs) {
	return sprintf("sh -c %s", shq(sprintf("%s & p=$!; ( trap 'kill $s 2>/dev/null; exit 0' TERM; sleep %d & s=$!; wait $s; kill $p 2>/dev/null; sleep 5; kill -9 $p 2>/dev/null ) & w=$!; wait $p; r=$?; kill $w 2>/dev/null; exit $r", cmd, secs))) + ' 2>/dev/null';
}
const timedOut = rc => rc == 143 || rc == 137;
// 自己的进程号（锁里记它）：popen 起的 sh 的父进程就是自己
let MYPID = null;
function mypid() { if (MYPID == null) MYPID = +sh('echo $PPID'); return MYPID; }
function readJson(f, d) { const s = fs.readfile(f); if (s == null) return d; try { return json(s); } catch (e) { return d; } }
function writeJson(f, o) { fs.writefile(f + '.tmp', sprintf('%J', o)); fs.rename(f + '.tmp', f); }
// 关键文件（升级状态、当前版本下载信息、待装、坏版本、最低版本、升级结果、暂停管控、在用副本）：同目录临时文件写 → 读回核对 → 改名 → 再读核对，
// 任何一步不对返回 false（闪存满、只读、短写），调用方决定能不能往下走
function writeSafe(f, data) {
	const tmp = f + '.tmp';
	if (fs.writefile(tmp, data) == null || fs.readfile(tmp) != data || !fs.rename(tmp, f)) { fs.unlink(tmp); return false; }
	return fs.readfile(f) == data;
}
function writeJsonSafe(f, o) { return writeSafe(f, sprintf('%J', o)); }
function rnd() { const f = fs.open('/dev/urandom', 'r'), b = f.read(2); f.close(); return (ord(b, 0) * 256 + ord(b, 1)) / 65535.0; }
function mtime(f) { const s = fs.stat(f); return s ? s.mtime : 0; }
function today(t) { const lt = localtime(t); return sprintf('%04d-%02d-%02d', lt.year, lt.mon, lt.mday); }
// 自己出的错：按天计数（今天、昨天），随心跳报；只有几个固定的键，出任何错都不影响升级。
// nousign 不算错：系统没有 usign、用了内置验签（每份新的升级信息记一次）
const UERR_KEYS = ['dl', 'sig', 'nousign', 'fail', 'rollback', 'self', 'step', 'ck'];
function uerr(k) {
	try {
		const d = today(now()), x = readJson(F('uerr.json'), null), o = {};
		if (type(x) == 'object') for (let day in keys(x)) if (day == d || day == today(now() - 86400)) o[day] = x[day];
		o[d] = o[d] ?? {};
		o[d][k] = (o[d][k] ?? 0) + 1;
		writeJson(F('uerr.json'), o);
	} catch (e) {}
}
// 关键文件分三种：没有（null）、能用（对象，且通过 ok 核对必需字段）、坏了（不是 JSON、不是对象、缺必需字段）。
// 坏了的改名成 <文件>.bad-<时间> 留现场、记错误，按没有返回；调用方据 bad 标记决定怎么收尾（升级状态坏了不能当没在升级）
let badSeen = {};
const isVer = x => type(x) == 'string' && !!match(x, /^[0-9]+(\.[0-9]+){1,3}$/);
function readKey(f, ok) {
	const s = fs.readfile(f);
	if (s == null) return null;
	let o = null;
	try { o = json(s); } catch (e) { o = null; }
	if (type(o) == 'object' && (!ok || ok(o))) return o;
	const to = f + '.bad-' + now();
	fs.rename(f, to);
	badSeen[f] = true;
	uerr('step');
	logErr('文件坏了，已改名留着：' + to);
	return null;
}
// 云端主地址和备用地址：主地址网络不通（没有 JSON 回包）时用备用
function cloudUrls() {
	const sys = getenv('DOTI_SYSROOT') || '';
	const a = getenv('DOTI_CLOUD') || trim(fs.readfile(sys + '/usr/share/doti/cloud') ?? '');
	const b = getenv('DOTI_CLOUD_BACKUP') ?? trim(fs.readfile(sys + '/usr/share/doti/cloud-backup') ?? '');
	return filter([a, b], (u, i) => u && (i == 0 || u != a));
}

// 版本比较
function vcmp(a, b) {
	const x = map(split(a ?? '0', '.'), n => +n), y = map(split(b ?? '0', '.'), n => +n);
	for (let i = 0; i < max(length(x), length(y)); i++) {
		const p = x[i] ?? 0, q = y[i] ?? 0;
		if (p != q) return p < q ? -1 : 1;
	}
	return 0;
}

// ---------- SHA-256 / HMAC ----------
const K = [
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
];
const M32 = 0xffffffff;
function rotr(x, n) { return ((x >> n) | (x << (32 - n))) & M32; }
function sha256raw(msg) {
	const L = length(msg);
	let bytes = [];
	for (let i = 0; i < L; i++) push(bytes, ord(msg, i));
	push(bytes, 0x80);
	while (length(bytes) % 64 != 56) push(bytes, 0);
	const bits = L * 8;
	for (let i = 7; i >= 0; i--) push(bytes, (bits >> (i * 8)) & 0xff);
	let h = [ 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 ];
	for (let off = 0; off < length(bytes); off += 64) {
		const w = [];
		for (let i = 0; i < 16; i++)
			w[i] = (bytes[off + i * 4] << 24) | (bytes[off + i * 4 + 1] << 16) | (bytes[off + i * 4 + 2] << 8) | bytes[off + i * 4 + 3];
		for (let i = 16; i < 64; i++) {
			const s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
			const s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
			w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & M32;
		}
		let a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
		for (let i = 0; i < 64; i++) {
			const S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
			const ch = (e & f) ^ ((e ^ M32) & g);
			const t1 = (hh + S1 + ch + K[i] + w[i]) & M32;
			const S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
			const maj = (a & b) ^ (a & c) ^ (b & c);
			const t2 = (S0 + maj) & M32;
			hh = g; g = f; f = e; e = (d + t1) & M32; d = c; c = b; b = a; a = (t1 + t2) & M32;
		}
		h = [ (h[0] + a) & M32, (h[1] + b) & M32, (h[2] + c) & M32, (h[3] + d) & M32, (h[4] + e) & M32, (h[5] + f) & M32, (h[6] + g) & M32, (h[7] + hh) & M32 ];
	}
	let out = '';
	for (let x in h) out += chr((x >> 24) & 0xff, (x >> 16) & 0xff, (x >> 8) & 0xff, x & 0xff);
	return out;
}
function hex(raw) { let s = ''; for (let i = 0; i < length(raw); i++) s += sprintf('%02x', ord(raw, i)); return s; }
function hmacSha256(key, msg) {
	if (length(key) > 64) key = sha256raw(key);
	let ipad = '', opad = '';
	for (let i = 0; i < 64; i++) {
		const k = i < length(key) ? ord(key, i) : 0;
		ipad += chr(k ^ 0x36);
		opad += chr(k ^ 0x5c);
	}
	return hex(sha256raw(opad + sha256raw(ipad + msg)));
}

// ---------- 内置验签（Ed25519，和 usign 同一算法、同一文件格式）：系统没有 usign 时用 ----------
// SHA-512 用两段 32 位拼 64 位；域 GF(2^255-19) 按 TweetNaCl 的写法拆成 16 段、每段 16 位，乘积都在 64 位整数范围内。
// 验的是公开数据，不需要常数时间。慢的路由器上一次要一两分钟，验过的会记下来不重算
const ED = (function() {
	function sl(a, s, e) { const o = []; e = e ?? length(a); for (let i = s ?? 0; i < e; i++) push(o, a[i]); return o; }
	const K5 = [
	0x428a2f98, 0xd728ae22, 0x71374491, 0x23ef65cd, 0xb5c0fbcf, 0xec4d3b2f, 0xe9b5dba5, 0x8189dbbc,
	0x3956c25b, 0xf348b538, 0x59f111f1, 0xb605d019, 0x923f82a4, 0xaf194f9b, 0xab1c5ed5, 0xda6d8118,
	0xd807aa98, 0xa3030242, 0x12835b01, 0x45706fbe, 0x243185be, 0x4ee4b28c, 0x550c7dc3, 0xd5ffb4e2,
	0x72be5d74, 0xf27b896f, 0x80deb1fe, 0x3b1696b1, 0x9bdc06a7, 0x25c71235, 0xc19bf174, 0xcf692694,
	0xe49b69c1, 0x9ef14ad2, 0xefbe4786, 0x384f25e3, 0x0fc19dc6, 0x8b8cd5b5, 0x240ca1cc, 0x77ac9c65,
	0x2de92c6f, 0x592b0275, 0x4a7484aa, 0x6ea6e483, 0x5cb0a9dc, 0xbd41fbd4, 0x76f988da, 0x831153b5,
	0x983e5152, 0xee66dfab, 0xa831c66d, 0x2db43210, 0xb00327c8, 0x98fb213f, 0xbf597fc7, 0xbeef0ee4,
	0xc6e00bf3, 0x3da88fc2, 0xd5a79147, 0x930aa725, 0x06ca6351, 0xe003826f, 0x14292967, 0x0a0e6e70,
	0x27b70a85, 0x46d22ffc, 0x2e1b2138, 0x5c26c926, 0x4d2c6dfc, 0x5ac42aed, 0x53380d13, 0x9d95b3df,
	0x650a7354, 0x8baf63de, 0x766a0abb, 0x3c77b2a8, 0x81c2c92e, 0x47edaee6, 0x92722c85, 0x1482353b,
	0xa2bfe8a1, 0x4cf10364, 0xa81a664b, 0xbc423001, 0xc24b8b70, 0xd0f89791, 0xc76c51a3, 0x0654be30,
	0xd192e819, 0xd6ef5218, 0xd6990624, 0x5565a910, 0xf40e3585, 0x5771202a, 0x106aa070, 0x32bbd1b8,
	0x19a4c116, 0xb8d2d0c8, 0x1e376c08, 0x5141ab53, 0x2748774c, 0xdf8eeb99, 0x34b0bcb5, 0xe19b48a8,
	0x391c0cb3, 0xc5c95a63, 0x4ed8aa4a, 0xe3418acb, 0x5b9cca4f, 0x7763e373, 0x682e6ff3, 0xd6b2b8a3,
	0x748f82ee, 0x5defb2fc, 0x78a5636f, 0x43172f60, 0x84c87814, 0xa1f0ab72, 0x8cc70208, 0x1a6439ec,
	0x90befffa, 0x23631e28, 0xa4506ceb, 0xde82bde9, 0xbef9a3f7, 0xb2c67915, 0xc67178f2, 0xe372532b,
	0xca273ece, 0xea26619c, 0xd186b8c7, 0x21c0c207, 0xeada7dd6, 0xcde0eb1e, 0xf57d4f7f, 0xee6ed178,
	0x06f067aa, 0x72176fba, 0x0a637dc5, 0xa2c898a6, 0x113f9804, 0xbef90dae, 0x1b710b35, 0x131c471b,
	0x28db77f5, 0x23047d84, 0x32caab7b, 0x40c72493, 0x3c9ebe0a, 0x15c9bebc, 0x431d67c4, 0x9c100d4c,
	0x4cc5d4be, 0xcb3e42b6, 0x597f299c, 0xfc657e2a, 0x5fcb6fab, 0x3ad6faec, 0x6c44198c, 0x4a475817
	];
	function sha512(msg) {
		let h = [0x6a09e667, 0xf3bcc908, 0xbb67ae85, 0x84caa73b, 0x3c6ef372, 0xfe94f82b, 0xa54ff53a, 0x5f1d36f1,
			0x510e527f, 0xade682d1, 0x9b05688c, 0x2b3e6c1f, 0x1f83d9ab, 0xfb41bd6b, 0x5be0cd19, 0x137e2179];
		const L = length(msg), b = [];
		for (let i = 0; i < L; i++) push(b, ord(msg, i));
		push(b, 0x80);
		while (length(b) % 128 != 112) push(b, 0);
		for (let i = 0; i < 8; i++) push(b, 0);
		const bits = L * 8;
		for (let i = 7; i >= 0; i--) push(b, (bits >> (i * 8)) & 0xff);
		const wh = [], wl = [];
		for (let off = 0; off < length(b); off += 128) {
			for (let i = 0; i < 16; i++) {
				const o = off + i * 8;
				wh[i] = (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
				wl[i] = (b[o + 4] << 24) | (b[o + 5] << 16) | (b[o + 6] << 8) | b[o + 7];
			}
			for (let i = 16; i < 80; i++) {
				// s0 = rotr1 ^ rotr8 ^ shr7 of w[i-15]；s1 = rotr19 ^ rotr61 ^ shr6 of w[i-2]
				let xh = wh[i - 15], xl = wl[i - 15];
				const s0h = ((xh >> 1) | (xl << 31)) ^ ((xh >> 8) | (xl << 24)) ^ (xh >> 7);
				const s0l = ((xl >> 1) | (xh << 31)) ^ ((xl >> 8) | (xh << 24)) ^ ((xl >> 7) | (xh << 25));
				xh = wh[i - 2]; xl = wl[i - 2];
				const s1h = ((xh >> 19) | (xl << 13)) ^ ((xl >> 29) | (xh << 3)) ^ (xh >> 6);
				const s1l = ((xl >> 19) | (xh << 13)) ^ ((xh >> 29) | (xl << 3)) ^ ((xl >> 6) | (xh << 26));
				const lo = (s0l & M32) + (s1l & M32) + wl[i - 16] + wl[i - 7];
				wl[i] = lo & M32;
				wh[i] = ((s0h & M32) + (s1h & M32) + wh[i - 16] + wh[i - 7] + (lo >> 32)) & M32;
			}
			let ah = h[0], al = h[1], bh = h[2], bl = h[3], ch = h[4], cl = h[5], dh = h[6], dl = h[7];
			let eh = h[8], el = h[9], fh = h[10], fl = h[11], gh = h[12], gl = h[13], hh = h[14], hl = h[15];
			for (let i = 0; i < 80; i++) {
				// S1 = rotr14 ^ rotr18 ^ rotr41 (e)；ch = (e&f) ^ (~e&g)
				const S1h = ((eh >> 14) | (el << 18)) ^ ((eh >> 18) | (el << 14)) ^ ((el >> 9) | (eh << 23));
				const S1l = ((el >> 14) | (eh << 18)) ^ ((el >> 18) | (eh << 14)) ^ ((eh >> 9) | (el << 23));
				const chh = (eh & fh) ^ ((eh ^ M32) & gh), chl = (el & fl) ^ ((el ^ M32) & gl);
				const t1l = hl + (S1l & M32) + chl + K5[i * 2 + 1] + wl[i];
				const t1h = (hh + (S1h & M32) + chh + K5[i * 2] + wh[i] + (t1l >> 32)) & M32;
				const t1lo = t1l & M32;
				// S0 = rotr28 ^ rotr34 ^ rotr39 (a)；maj
				const S0h = ((ah >> 28) | (al << 4)) ^ ((al >> 2) | (ah << 30)) ^ ((al >> 7) | (ah << 25));
				const S0l = ((al >> 28) | (ah << 4)) ^ ((ah >> 2) | (al << 30)) ^ ((ah >> 7) | (al << 25));
				const mjh = (ah & bh) ^ (ah & ch) ^ (bh & ch), mjl = (al & bl) ^ (al & cl) ^ (bl & cl);
				const t2l = (S0l & M32) + mjl, t2h = ((S0h & M32) + mjh + (t2l >> 32)) & M32, t2lo = t2l & M32;
				hh = gh; hl = gl; gh = fh; gl = fl; fh = eh; fl = el;
				const el2 = dl + t1lo; eh = (dh + t1h + (el2 >> 32)) & M32; el = el2 & M32;
				dh = ch; dl = cl; ch = bh; cl = bl; bh = ah; bl = al;
				const al2 = t1lo + t2lo; ah = (t1h + t2h + (al2 >> 32)) & M32; al = al2 & M32;
			}
			const v = [ah, al, bh, bl, ch, cl, dh, dl, eh, el, fh, fl, gh, gl, hh, hl];
			for (let i = 0; i < 16; i += 2) {
				const lo = h[i + 1] + v[i + 1];
				h[i] = (h[i] + v[i] + (lo >> 32)) & M32; h[i + 1] = lo & M32;
			}
		}
		const out = [];
		for (let x in h) push(out, (x >> 24) & 0xff, (x >> 16) & 0xff, (x >> 8) & 0xff, x & 0xff);
		return out;
	}

	// ---------- 域 GF(2^255-19)：16 段，每段 16 位 ----------
	function gf(a) { const o = []; for (let i = 0; i < 16; i++) o[i] = a?.[i] ?? 0; return o; }
	const gf0 = gf(), gf1 = gf([1]);
	const D2 = [0xf159, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0, 0xd130, 0xeef3, 0x80f2, 0x198e, 0xfce7, 0x56df, 0xd9dc, 0x2406];
	const Dc = [0x78a3, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070, 0xe898, 0x7779, 0x4079, 0x8cc7, 0xfe73, 0x2b6f, 0x6cee, 0x5203];
	const X = [0xd51a, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c, 0xdc5c, 0xfdd6, 0xe231, 0xc0a4, 0x53fe, 0xcd6e, 0x36d3, 0x2169];
	const Y = [0x6658, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666];
	const I = [0xa0b0, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43, 0xd7a7, 0x3dfb, 0x0099, 0x2b4d, 0xdf0b, 0x4fc1, 0x2480, 0x2b83];

	function car(o) {
		for (let i = 0; i < 16; i++) {
			o[i] += 65536;
			const c = o[i] >> 16;
			if (i < 15) o[i + 1] += c - 1; else o[0] += 38 * (c - 1);
			o[i] -= c << 16;
		}
	}
	function A(a, b) { const o = []; for (let i = 0; i < 16; i++) o[i] = a[i] + b[i]; return o; }
	function Z(a, b) { const o = []; for (let i = 0; i < 16; i++) o[i] = a[i] - b[i]; return o; }
	function Mul(a, b) {
		const t = [];
		for (let i = 0; i < 31; i++) t[i] = 0;
		for (let i = 0; i < 16; i++) { const x = a[i]; for (let j = 0; j < 16; j++) t[i + j] += x * b[j]; }
		for (let i = 0; i < 15; i++) t[i] += 38 * t[i + 16];
		const o = sl(t, 0, 16);
		car(o); car(o);
		return o;
	}
	function Sq(a) { return Mul(a, a); }
	function inv(i) { let c = i; for (let a = 253; a >= 0; a--) { c = Sq(c); if (a != 2 && a != 4) c = Mul(c, i); } return c; }
	function pow2523(i) { let c = i; for (let a = 250; a >= 0; a--) { c = Sq(c); if (a != 1) c = Mul(c, i); } return c; }
	function pack(n) {
		const t = sl(n);
		car(t); car(t); car(t);
		for (let j = 0; j < 2; j++) {
			const m = [];
			m[0] = t[0] - 0xffed;
			for (let i = 1; i < 15; i++) { m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1); m[i - 1] &= 0xffff; }
			m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
			const b = (m[15] >> 16) & 1;
			m[14] &= 0xffff;
			if (!b) for (let i = 0; i < 16; i++) t[i] = m[i];
		}
		const o = [];
		for (let i = 0; i < 16; i++) { o[2 * i] = t[i] & 0xff; o[2 * i + 1] = (t[i] >> 8) & 0xff; }
		return o;
	}
	function eq32(a, b) { for (let i = 0; i < 32; i++) if (a[i] != b[i]) return false; return true; }
	function neq(a, b) { return !eq32(pack(a), pack(b)); }
	function par(a) { return pack(a)[0] & 1; }
	function unpack(n) { const o = []; for (let i = 0; i < 16; i++) o[i] = n[2 * i] + (n[2 * i + 1] << 8); o[15] &= 0x7fff; return o; }

	// ---------- 点（扩展坐标 [X, Y, Z, T]） ----------
	function add(p, q) {
		let a = Mul(Z(p[1], p[0]), Z(q[1], q[0])), b = Mul(A(p[0], p[1]), A(q[0], q[1]));
		let c = Mul(Mul(p[3], q[3]), D2), d = Mul(p[2], q[2]);
		d = A(d, d);
		const e = Z(b, a), f = Z(d, c), g = A(d, c), h = A(b, a);
		return [Mul(e, f), Mul(h, g), Mul(g, f), Mul(e, h)];
	}
	// [s]q：s 是 32 字节小端（公开数据，不用常数时间）
	function scalarmult(q, s) {
		let p = [gf0, gf1, gf1, gf0];
		for (let i = 255; i >= 0; i--) {
			p = add(p, p);
			if ((s[i >> 3] >> (i & 7)) & 1) p = add(p, q);
		}
		return p;
	}
	function packPoint(p) {
		const zi = inv(p[2]), tx = Mul(p[0], zi), ty = Mul(p[1], zi), r = pack(ty);
		r[31] ^= par(tx) << 7;
		return r;
	}
	// 公钥解成点并取负（验签算 [s]B - [h]A 用）；不在曲线上回 null
	function unpackneg(pk) {
		const r2 = gf1, r1 = unpack(pk);
		let num = Sq(r1), den = Mul(num, Dc);
		num = Z(num, r2); den = A(r2, den);
		const den2 = Sq(den), den4 = Sq(den2), den6 = Mul(den4, den2);
		let t = Mul(Mul(den6, num), den);
		t = pow2523(t);
		t = Mul(Mul(Mul(t, num), den), den);
		let r0 = Mul(t, den);
		let chk = Mul(Sq(r0), den);
		if (neq(chk, num)) r0 = Mul(r0, I);
		chk = Mul(Sq(r0), den);
		if (neq(chk, num)) return null;
		if (par(r0) == (pk[31] >> 7)) r0 = Z(gf0, r0);
		return [r0, r1, r2, Mul(r0, r1)];
	}
	// 64 字节小端数 mod L
	const LL = [0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10];
	function modL(x) {
		for (let i = 63; i >= 32; i--) {
			let carry = 0, j = i - 32;
			for (; j < i - 12; j++) { x[j] += carry - 16 * x[i] * LL[j - (i - 32)]; carry = (x[j] + 128) >> 8; x[j] -= carry << 8; }
			x[j] += carry; x[i] = 0;
		}
		let carry = 0;
		for (let j = 0; j < 32; j++) { x[j] += carry - (x[31] >> 4) * LL[j]; carry = x[j] >> 8; x[j] &= 255; }
		for (let j = 0; j < 32; j++) x[j] -= carry * LL[j];
		const r = [];
		for (let i = 0; i < 32; i++) { x[i + 1] += x[i] >> 8; r[i] = x[i] & 255; }
		return r;
	}
	function bytes(s) { const o = []; for (let i = 0; i < length(s); i++) push(o, ord(s, i)); return o; }
	function str(a) { let s = ''; for (let x in a) s += chr(x); return s; }
	// s < L（拒绝可塑签名）
	function sOk(s) { for (let i = 31; i >= 0; i--) { if (s[i] < LL[i]) return true; if (s[i] > LL[i]) return false; } return false; }

	function verify(pk, msg, sig) {
		if (length(pk) != 32 || length(sig) != 64) return false;
		const P = bytes(pk), Sg = bytes(sig), R = sl(Sg, 0, 32), s = sl(Sg, 32);
		if (!sOk(s)) return false;
		const q = unpackneg(P);
		if (!q) return false;
		const h = modL(sha512(substr(sig, 0, 32) + pk + msg));
		const p = add(scalarmult(q, h), scalarmult([X, Y, gf1, Mul(X, Y)], s));
		return eq32(packPoint(p), R);
	}
	// usign 文件第二行是 base64：公钥 'Ed' + 指纹 8 + 公钥 32，签名 'Ed' + 指纹 8 + 签名 64；指纹要对上
	function b64line(text) { const l = split(trim(text ?? ''), '\n'); return length(l) >= 2 && index(l[0], 'untrusted comment: ') == 0 ? b64dec(trim(l[1])) : null; }
	return {
		sha512,
		usignVerify: function(pubText, sigText, msg) {
			const p = b64line(pubText), s = b64line(sigText);
			if (p == null || s == null || length(p) != 42 || length(s) != 74 || substr(p, 0, 2) != 'Ed' || substr(s, 0, 2) != 'Ed' || substr(p, 2, 8) != substr(s, 2, 8)) return false;
			return verify(substr(p, 10, 32), msg, substr(s, 10, 64));
		}
	};
})();

// ---------- 包管理器 ----------
// OpenWrt 25.x 起用 apk，以前用 opkg；本地包、下载的文件、校验值都按格式分
function pm() {
	if (!cfg.pm) cfg.pm = fs.stat('/bin/opkg') || fs.stat('/usr/bin/opkg') ? 'opkg' : fs.stat('/usr/bin/apk') ? 'apk' : 'opkg';
	return cfg.pm;
}
function ext() { return pm() == 'apk' ? 'apk' : 'ipk'; }
// 这次要用的包：{ file, sha256, size, urls }；apk 系统只认签名信息里的 apk 那组（下载地址也用它自己的 urls），没有就不升级
function pkgOf(o) {
	if (pm() == 'apk') return o.apk ? { file: o.apk.file ?? PKG + '-' + o.version + '-r1.apk', sha256: o.apk.sha256, size: o.apk.size, urls: o.apk.urls ?? [] } : null;
	return { file: o.file ?? (o.pkg == UPKG ? UPKG + '_' + o.version + '.uc' : PKG + '_' + o.version + '-1_all.ipk'), sha256: o.sha256, size: o.size, urls: [ ...(o.urls ?? []), ...(o.url ? [ o.url ] : []) ] };
}
// 回滚不在闪存里留安装包：只记当前版本的签名下载信息（cur-info.json，几百字节）。
// 升级前按它把当前版本下载到内存（/tmp）当回滚包；内存里的没了（中途重启）就在放开网络后按它重新下载
function newFile() { return cfg.tmp + '/doti-new.' + ext(); }
function sha256file(f) { const m = match(sh('sha256sum ' + shq(f) + ' 2>/dev/null'), /^([0-9a-f]{64})/); return m ? m[1] : ''; }
// ---------- 主程序的状态 ----------
function identity() { return readJson(cfg.etc + '/identity.json', {}); }
function mainVersion() { const v = match(fs.readfile(cfg.main) ?? '', /const VERSION = '([^']+)'/); return v ? v[1] : ''; }
function installed() {
	const m = pm() == 'apk'
		? match(sh(cfg.apk + ' list -I ' + PKG + ' 2>/dev/null'), regexp('(^|\n)' + PKG + '-([0-9][0-9A-Za-z.~+_]*)-r[0-9]+ '))
		: match(sh(cfg.opkg + ' status ' + PKG + ' 2>/dev/null'), /Version: ([0-9A-Za-z.~+-]+)/);
	return m ? replace(m[length(m) - 1], /-r?[0-9]+$/, '') : mainVersion();
}
// 现在的主程序版本：以程序文件里写的版本为准。第三方软件源（Kwrt 等）重新打包时包版本可能带自己的修订号（2.4.4-r8），
// 甚至和内容对不上；报到、领下载信息、判断要不要升级都看它。包管理器的版本只用来判断升级时包装上没有、有没有半装。
// 例外是半装（包数据库还是旧的、程序文件已是没装好的目标，文件版本没体检过）：沿用半装前的版本，
// 回滚依据、报到、下一次升级的旧版本都照它，等修复版装上。半装在回滚时确认，记进 half.json（包号、文件号、半装前版本），
// 之后补救失败、重试都沿用；包号或文件号一变（装上了别的）就不再算。
// 2.3.1 以前留下的半装没有 half.json：上次结果是没成功的这个文件版本、包号还是上次的旧版本，也按半装算
function halfOf() {
	const h = readJson(F('half.json'), null);
	return type(h) == 'object' && isVer(h.prev) && h.pkg == installed() && h.file == mainVersion() ? h : null;
}
function curVer() {
	const m = mainVersion(), p = installed();
	if (!m) return p;
	if (m == p) return m;
	const h = halfOf();
	if (h) return h.prev;
	const l = readJson(F('last.json'), null);
	return type(l) == 'object' && l.to == m && l.result != 'ok' && isVer(l.prev) && p == l.prev ? l.prev : m;
}

// apk 装本地包也会先下载全部软件源索引（官方源在国内要一两分钟），先不联网装，缺依赖再联网
// opkg 装本地包要的依赖本机没有（新版本加了依赖，路由器上又没有软件源列表）会装不上：更新软件源列表再装，
// 官方源在国内偶尔下载失败，最多再试两次
// 相同版本不能用强制重装：opkg 会先按真正卸载调用旧包脚本，撤掉用户网络。
// 已经写入目标版本但装包失败时也不能靠下一次 no-op 掩盖失败。
// 装包的输出和退出码留一份（升级失败时随现场上传，见 sceneUp）
const PKGLOG = () => cfg.tmp + '/doti-update-pkg.log';
// 包管理器每条命令最多 10 分钟，一次 pkgInstall 合计最多 30 分钟（按开机时长）：卡住的命令不会让常驻进程停住、看门狗失效。
// 超时了不再重试、不更新软件源（pkgTimeout），由调用方保持放开、过一阵再回滚，不在刚杀掉的包管理器后面马上装第二次
const PM_MAX = +(getenv('DOTI_PM_TIMEOUT') || 600), PM_BUDGET = 1800;
let pkgRc = null, pkgTimeout = false, pkgStart = 0;
// 这一条命令最多能用多久：不超过给的上限，也不超过这次装包剩下的总预算；预算用完返回 0（不再发起命令，按超时算）
function pkgLeft(cap) { const u = uptime(); return pkgStart > 0 && u > 0 ? max(0, min(cap, int(PM_BUDGET - (u - pkgStart)))) : cap; }
function pkgRun(cmd) {
	const lim = pkgLeft(PM_MAX);
	if (lim < 1) { pkgTimeout = true; pkgRc = 143; logErr('装包：总时限已用完，不再发起'); return pkgRc; }
	pkgRc = system(limited(cmd + ' >>' + shq(PKGLOG()) + ' 2>&1', lim));
	if (timedOut(pkgRc)) { pkgTimeout = true; logErr(sprintf('装包：包管理器 %d 秒没结束，已停掉', lim)); }
	return pkgRc;
}
function pkgOver() { const u = uptime(); return pkgTimeout || (pkgStart > 0 && u - pkgStart > PM_BUDGET); }
// 包管理器被别的程序占着（多半是刚装好时的后台补装正在装组件）：不是缺依赖，等一会儿再装（每 15 秒、最多 5 分钟），不算失败。
// 不等的话会走「缺依赖 → 更新软件源再装」，几秒内连败、白白回滚
const PM_LOCKED = /Could not lock|Unable to lock|Resource temporarily unavailable|database is locked/i;
function pkgTry(cmd) {
	for (let i = 0; ; i++) {
		const at = length(fs.readfile(PKGLOG()) ?? '');
		if (pkgRun(cmd) == 0) return 0;
		if (pkgOver() || i >= 20 || !match(substr(fs.readfile(PKGLOG()) ?? '', at), PM_LOCKED)) return pkgRc;
		if (i == 0) logWarn('装包：包管理器正被别的程序占着（多半是后台在补装组件），等它装完再装');
		logDebug(sprintf('装包：包管理器被占着，第 %d 次等待', i + 1));
		system('sleep ' + (+(getenv('DOTI_PM_LOCK_WAIT') ?? 15)));
	}
}
function pkgInstall(f, ver) {
	if (installed() == ver) { log('拒绝同版本覆盖安装；需要修复时请使用不同版本的修复包'); return false; }
	fs.writefile(PKGLOG(), ''); pkgRc = null; pkgTimeout = false; pkgStart = uptime();
	if (pm() != 'apk') {
		const cmd = sprintf('%s install --force-downgrade %s', cfg.opkg, shq(f));
		if (pkgTry(cmd) == 0) return true;
		for (let i = 1; i <= 2 && !pkgOver(); i++) {
			if (installed() == ver) return false;
			log(sprintf('装不上（可能缺依赖），更新软件源列表后再装（第 %d 次）', i));
			// 软件源连不上时 opkg update 可能卡很久：限 5 分钟
			const ul = pkgLeft(300);
			if (ul < 1 || timedOut(system(limited(sprintf('%s update >/dev/null 2>&1', cfg.opkg), ul) + ' >/dev/null 2>&1'))) { pkgTimeout = true; logErr('装包：更新软件源列表超时，已停掉'); return false; }
			if (pkgTry(cmd) == 0) return true;
		}
		return false;
	}
	if (pkgTry(sprintf('%s add --allow-untrusted --no-network %s', cfg.apk, shq(f))) == 0) return true;
	if (installed() == ver || pkgOver()) return false;
	return pkgTry(sprintf('%s add --allow-untrusted %s', cfg.apk, shq(f))) == 0;
}

// ---------- 云端 ----------
function post(op, body) {
	const us = cloudUrls(), id = identity();
	if (!length(us) || !id.id || !id.key) return null;
	const ts = now(), b = sprintf('%J', body ?? {});
	const f = cfg.tmp + '/doti-update-req.json';
	fs.writefile(f, sprintf('%J', { op, id: id.id, ts, body: b, sig: hmacSha256(id.key, 'doti1|req|' + op + '|' + ts + '|' + b) }));
	fs.chmod(f, 0600);
	let r = null;
	for (let u in us) {
		const out = sh(limited(sprintf('%s -q -T 30 -O - --post-file=%s %s 2>/dev/null', cfg.fetch, shq(f), shq(u)), 90));
		try { r = json(out); } catch (e) { r = null; }
		if (type(r) == 'object') break;
		r = null;
		if (u != us[length(us) - 1]) log('云端主地址不通，换备用地址');
	}
	fs.unlink(f);
	return r;
}
function clockFix(cloudNow) {
	if (type(cloudNow) != 'int' || getenv('DOTI_NOW')) return;
	if (cloudNow - time() > CLOCK_FIX || time() - cloudNow > CLOCK_FIX) { system(['date', '-s', '@' + cloudNow]); log('用云端时间校时'); }
	fs.mkdir(cfg.run, 0700);
	writeJson(cfg.run + '/clock', { src: 'cloud', at: cloudNow });
}

// ---------- 验签、下载 ----------
function pubkey() { return getenv('DOTI_UPD_PUB') || cfg.share + '/doti-release.pub'; }
// 系统有没有 usign：有就用它（快）；没有（Kwrt 等固件不带）用内置验签
function haveUsign() { return index(cfg.usign, '/') >= 0 ? !!fs.stat(cfg.usign) : system('command -v ' + shq(cfg.usign) + ' >/dev/null 2>&1') == 0; }
// 验签结果记下来（sigok.json）：云端每次报到给同一份目标版本，慢路由器上内置验签不重算。
// 键是（公钥 + 升级信息 + 签名）的摘要：换了公钥，旧结果自然对不上，要重新验。
// ok：验过的最近 8 份；bad：内置验签没通过的最近 8 份和时间，1 天内同一份不再重算（坏回包不会每次报到都占一两分钟 CPU），过了 1 天再验一次
const SIG_KEEP = 8, SIG_BAD_TTL = 86400;
function sigCache() {
	const c = readJson(F('sigok.json'), null);
	return { ok: type(c?.ok) == 'array' ? c.ok : [], bad: type(c?.bad) == 'array' ? filter(c.bad, b => type(b) == 'array' && length(b) == 2) : [] };
}
function sigSave(c) {
	while (length(c.ok) > SIG_KEEP) shift(c.ok);
	while (length(c.bad) > SIG_KEEP) shift(c.bad);
	fs.mkdir(cfg.dir, 0700);
	writeJson(F('sigok.json'), c);
}
function sigOk(x) {
	const pub = fs.readfile(pubkey());
	if (pub == null || pub == '') { log('读不到发布公钥 ' + pubkey()); return false; }
	const k = hex(sha256raw(pub + '\n' + x.info + '\n' + x.sig)), c = sigCache(), t = now();
	if (index(c.ok, k) >= 0) return true;
	for (let b in c.bad) if (b[0] == k && t - b[1] >= 0 && t - b[1] < SIG_BAD_TTL) return false;
	let ok = false;
	if (haveUsign()) {
		const m = cfg.tmp + '/doti-update-info', s = m + '.sig';
		fs.writefile(m, x.info); fs.writefile(s, x.sig);
		ok = system(sprintf('%s -V -q -m %s -x %s -p %s >/dev/null 2>&1', cfg.usign, shq(m), shq(s), shq(pubkey()))) == 0;
		fs.unlink(m); fs.unlink(s);
		if (ok) { push(c.ok, k); sigSave(c); }
		return ok;
	}
	uerr('nousign');
	log('系统没有 usign，用内置验签（慢的路由器上要一两分钟）');
	ok = ED.usignVerify(pub, x.sig, x.info);
	c.bad = filter(c.bad, b => b[0] != k);
	if (ok) push(c.ok, k); else push(c.bad, [ k, t ]);
	sigSave(c);
	return ok;
}
// 签名的信息 { info: "<JSON 文本>", sig: "<usign 签名文件内容>" } → 解开的对象
function signed(x) {
	if (type(x?.info) != 'string' || type(x?.sig) != 'string' || length(x.info) > 4096 || length(x.sig) > 512) return null;
	if (!sigOk(x)) { uerr('sig'); log('升级信息验签不对，丢弃'); return null; }
	let o = null;
	try { o = json(x.info); } catch (e) { return null; }
	const okUrl = u => type(u) == 'string' && length(u) <= 512 && !!match(u, /^https:\/\/[^ '"]+$/);
	if (type(o) != 'object' || !match(o.version ?? '', /^[0-9]+(\.[0-9]+){1,3}$/) || (o.url != null && !okUrl(o.url)) ||
		(o.urls != null && (type(o.urls) != 'array' || length(o.urls) > 8 || length(filter(o.urls, u => !okUrl(u))))) ||
		(o.tag != null && !match('' + o.tag, /^[A-Za-z0-9._-]{1,32}$/)) || (o.file != null && !match('' + o.file, /^[A-Za-z0-9._-]{1,96}$/)) ||
		!match(o.sha256 ?? '', /^[0-9a-f]{64}$/) || type(o.size) != 'int' || o.size <= 0 || o.size > 4 * 1024 * 1024) return null;
	if (o.apk != null && (type(o.apk) != 'object' || (o.apk.file != null && !match('' + o.apk.file, /^[A-Za-z0-9._-]{1,96}$/)) ||
		(o.apk.urls != null && (type(o.apk.urls) != 'array' || length(o.apk.urls) > 8 || length(filter(o.apk.urls, u => !okUrl(u))))) ||
		!match(o.apk.sha256 ?? '', /^[0-9a-f]{64}$/) || type(o.apk.size) != 'int' || o.apk.size <= 0 || o.apk.size > 4 * 1024 * 1024)) return null;
	return o;
}
// 下载地址按顺序
function sources(o, p) {
	const out = [];
	for (let u in p.urls ?? []) if (index(out, u) < 0) push(out, u);
	const file = p.file;
	const tag = o.tag ?? (o.pkg == UPKG ? null : 'v' + o.version);
	if (tag) for (let m in MIRRORS) push(out, replace(replace(m, '{tag}', tag), '{file}', file));
	return out;
}
// 逐个源下载，大小和 sha256 都对才算
// 升级程序副本不分格式（p 不给时按 ipk 那组）
function download(o, f, p) {
	if (!p) p = { file: o.file ?? UPKG + '_' + o.version + '.uc', sha256: o.sha256, size: o.size, urls: [ ...(o.urls ?? []), ...(o.url ? [ o.url ] : []) ] };
	for (let u in sources(o, p)) {
		fs.unlink(f);
		system(limited(sprintf('%s -q -T 60 -O %s %s >/dev/null 2>&1', cfg.fetch, shq(f), shq(u)), 300));   // -T 只管没动静多久，慢慢滴的另限总时长
		const s = fs.stat(f);
		if (s && s.size == p.size && sha256file(f) == p.sha256) return true;
		log('下载源不可用或校验不对，换下一个：' + u);
	}
	fs.unlink(f);
	return false;
}
function freeKB(path) { const m = match(sh('df -Pk ' + shq(path ?? cfg.overlay) + ' 2>/dev/null | tail -1'), /[ \t]([0-9]+)[ \t]+[0-9]+%/); return m ? +m[1] : null; }
function memoryKB() {
	const m = match(fs.readfile(cfg.sys + '/proc/meminfo') ?? '', /MemAvailable:[ \t]+([0-9]+)/);
	return m ? +m[1] : null;
}
function ramPkg() { return cfg.tmp + '/doti-rollback.' + ext(); }
function ramOk(st) { if (!st?.ram) return false; return st.ram.version == st.prev && match(st.ram.sha256 ?? '', /^[0-9a-f]{64}$/) && fs.stat(ramPkg())?.size == st.ram.size && sha256file(ramPkg()) == st.ram.sha256; }
// 记下的当前版本下载信息（验签过、版本对得上才算）
function curInfo(v) {
	const x = readKey(F('cur-info.json')), o = x ? signed(x) : null;
	return o && o.pkg == PKG && pkgOf(o) && o.version == (v ?? curVer()) ? o : null;
}
// 写不上不挡升级收尾：旧的下载信息版本对不上就不算数，报到时 haveCurrent 为假、云端补发
function saveCurInfo(x) {
	if (type(x) != 'object') return;
	fs.mkdir(cfg.dir, 0700);
	if (!writeJsonSafe(F('cur-info.json'), x)) { uerr('step'); logErr('当前版本的下载信息没写上（闪存满或只读），下次报到再取'); }
}
// 以前的升级程序在闪存里留的回滚包和记录：不再需要，清掉腾出空间（有没收尾的升级时先留着，回滚可能还要用）
const OLD_PKGS = ['current.ipk', 'current.apk', 'prev.ipk', 'prev.apk', 'current.json'];
function dropOldPkgs() {
	if (fs.stat(F('state.json'))) return;
	let n = 0;
	for (let f in OLD_PKGS) if (fs.stat(F(f))) { fs.unlink(F(f)); n++; }
	if (n) log('闪存里不再存回滚用的安装包，已清掉以前留的 ' + n + ' 个文件');
}
// 回滚用的旧版本安装包：升级前下到内存里的那份校验对就用；没了按记下的下载信息重新下载。
// 以前的升级程序留在闪存里的回滚包（升级途中换成了新升级程序）也认
function oldPkg(prev, st) {
	if (ramOk(st)) return ramPkg();
	const c = readJson(F('current.json'), null), legacy = F('current.' + ext());
	if (c?.version == prev && fs.stat(legacy) && (c.sha256 == null || sha256file(legacy) == c.sha256)) return legacy;
	// 记下的下载信息已经换成新版本的（成功收尾途中断电）：用升级开始时存进状态的旧版本签名信息
	let ci = curInfo(prev);
	if (!ci && type(st?.cur) == 'object') { const o = signed(st.cur); if (o && o.pkg == PKG && o.version == prev && pkgOf(o)) ci = o; }
	const op = ci ? pkgOf(ci) : null;
	if (op && download(ci, ramPkg(), op)) { log('回滚用的旧版本安装包已重新下载'); return ramPkg(); }
	return null;
}
function savedState(st) { return writeJsonSafe(F('state.json'), st); }

// ---------- 锁 ----------
// 锁是目录（mkdir 原子），里面 pid 文件记持有者。持有者进程不在了就接管；还在就不抢，不管拿了多久（装包有总时限，不会无限卡）。
// 进程号被别的程序重用：有 /proc 时核对命令行里有 doti-update / ucode。没有 pid 文件的（老版本留下的、刚建还没写）按目录时间，超过 30 分钟清掉。
// 放锁只放自己的。held：这个进程拿着锁（出异常时据此放掉）
let held = false;
const LOCK = () => cfg.tmp + '/doti-updater.lock';
function alive(pid) {
	if (pid <= 0 || system(sprintf('kill -0 %d 2>/dev/null', pid)) != 0) return false;
	const c = fs.readfile('/proc/' + pid + '/cmdline');
	return c == null || index(c, 'doti-update') >= 0 || index(c, 'ucode') >= 0;
}
function lockDrop(l) { fs.unlink(l + '/pid'); fs.rmdir(l); }
function lock() {
	const l = LOCK(), st = fs.stat(l);
	if (st) {
		const pid = +(trim(fs.readfile(l + '/pid') ?? '') || 0);
		if (pid > 0 && pid != mypid() && !alive(pid)) { lockDrop(l); log(sprintf('接管锁：持有者（进程 %d）已经不在', pid)); }
		else if (!pid && time() - st.mtime > LOCK_STALE) { lockDrop(l); log('清掉残留的锁'); }
	}
	held = fs.mkdir(l) != null;
	if (held) fs.writefile(l + '/pid', '' + mypid());
	return held;
}
function unlock() {
	const l = LOCK(), pid = +(trim(fs.readfile(l + '/pid') ?? '') || 0);
	if (!pid || pid == mypid()) lockDrop(l);
	else logWarn(sprintf('锁已经被进程 %d 接管，不放别人的锁', pid));
	held = false;
}

// ---------- 放开网络 ----------
// 停管控、删掉一点守护的全部规则表（限速、屏蔽、统计），孩子网络全部放开。管控程序坏到停不下来也照样删表。
// 宁可短时间不管，也不能卡在限速、全家没法上网
const TABLES = ['doti', 'doti_limit', 'doti_dns'];
const isNum = x => type(x) == 'int' || type(x) == 'double';
// 一点守护的规则表还在不在（任何一张：限速、统计、屏蔽 DNS 转发卡住都会影响孩子上网）
// 查不了（nft list tables 本身失败）返回 null：查询失败不能当成表不在
function tablesOn() {
	const out = sh(cfg.nft + ' list tables 2>/dev/null; echo "rc=$?"'), m = match(out, /rc=([0-9]+)$/);
	if (!m || +m[1] != 0) return null;
	const ls = map(split(out, '\n'), l => trim(l));
	return filter(TABLES, t => index(ls, 'table inet ' + t) >= 0);
}
// 规则在不在；查不了按在算（放开后恢复不在查不清时拉起管控）
function rulesOn() { const t = tablesOn(); return t == null || length(t) > 0; }
// 删三张规则表，删完复查：还在就再删一次，仍在记错误；查不了也记错误（都返回 false，不说「已放开」）
function dropTables() {
	for (let i = 0; i < 2; i++) {
		for (let t in TABLES) system(sprintf('%s delete table inet %s >/dev/null 2>&1', cfg.nft, t));
		const left = tablesOn();
		if (left != null && !length(left)) return true;
		const what = left == null ? '查不了规则表（nft 查询失败）' : '规则表还在（' + join('、', left) + '）';
		if (i) logErr('放开网络：' + what + '，没法确认已放开，孩子网络可能还在管控');
		else logWarn('放开网络：删过之后' + what + '，再删一次');
	}
	return false;
}
// 放开的起点（按开机时长）记在内存盘：放开后恢复从这里起算，不按开机时长或状态文件的年龄
let lastOpen = true;   // 最近一次放开确认删干净了没有（结果原因里如实写）
const openTxt = () => lastOpen ? '已放开网络' : '已尝试放开网络但没确认规则表都删掉';
function failOpen() {
	system(sprintf('%s stop >/dev/null 2>&1', shq(cfg.initd)));
	const ok = dropTables();
	lastOpen = ok;
	fs.mkdir(cfg.run, 0700);
	writeJson(cfg.run + '/open.json', { up: uptime(), at: now() });
	if (ok) log('已放开网络：管控已停，三张规则表确认都已删除');
	return ok;
}
function mainStart() { return system(sprintf('%s start >/dev/null 2>&1', shq(cfg.initd))); }

// ---------- 暂停管控（hold.json） ----------
// 升级、回滚、等旧版本安装包、回滚不了时写在闪存里：{ why, at, until[, ver] }。重启路由器、手动重启服务也一直有效，
// 主程序启动和每一圈都看它：有效期内不下发规则、不计时（等同放开），只照常写状态和自检，供体检判断；看门狗和放开后恢复都不动。
// 过了 until 自动失效（离 until 超过 2 天的也不算，防时间异常），带 ver 的只对这个版本的主程序有效（装上别的版本就不再挡）。
// 回滚不了（fail）、再试运行（retry）的到期也不失效（主程序那边照样暂停），只表示可以再试运行一次：由放开后恢复处理，体检通过才清掉。
// 回到健康的版本（升级成功、回滚成功）就清掉
const HOLD_TRIAL = 3600, HOLD_FAIL = 86400, HOLD_MAX = 2 * 86400;
const HOLD_WHY = { upgrade: '升级试运行', rollback: '回滚试运行', rbwait: '回滚等旧版本安装包', fail: '回滚不了', retry: '回滚不了后再试运行' };
// 写上了返回 true；写不上记错误返回 false（升级前写不上就不开始升级）
function holdSet(why, secs, ver) {
	const h = { why, at: now(), until: now() + secs };
	if (ver) h.ver = ver;
	fs.mkdir(cfg.dir, 0700);
	if (!writeJsonSafe(F('hold.json'), h)) { uerr('step'); logErr('暂停管控的标记没写上（闪存满或只读）'); return false; }
	logDebug(sprintf('暂停管控：%s，%d 秒内有效', HOLD_WHY[why] ?? why, secs));
	return true;
}
function holdClear() {
	if (!fs.stat(F('hold.json'))) return true;
	fs.unlink(F('hold.json'));
	if (fs.stat(F('hold.json'))) { uerr('step'); logErr('暂停管控的标记删不掉，主程序会一直不管控，要人工处理'); return false; }
	log('解除暂停管控');
	return true;
}
// 到期时间离现在超过 2 天（系统时间改过）：不当失效，按现在重算（回滚不了的 1 天，其余 1 小时），主程序那边也照样暂停。
// 回滚不了、再试运行的到期了返回带 due 的（还在暂停，可以再试运行了）
function holdOn() {
	const h = readJson(F('hold.json'), null), t = now();
	if (type(h) != 'object' || !isNum(h.until)) return null;
	if (h.until <= t) return h.ver != null && h.ver == mainVersion() && (h.why == 'fail' || h.why == 'retry') ? { ...h, due: true } : null;
	if (h.until - t > HOLD_MAX) {
		h.until = t + (h.why == 'fail' ? HOLD_FAIL : HOLD_TRIAL);
		if (writeJsonSafe(F('hold.json'), h)) log('暂停管控的到期时间不对（系统时间改过），按现在重算');
	}
	return h.ver == null || h.ver == mainVersion() ? h : null;
}

// ---------- 体检、回滚 ----------
// 网络现状（体检比的是升级前后）：
//   down  一点守护用到的射频（上面有 DOTI- 开头的 WiFi，或接在孩子网络 doti1–3 上；读不到接口信息的按用到算）没禁用却没起来
//   other 没用到的射频没起来（只记、不算失败）
//   br    孩子网桥 br-doti* 在不在
// 读不到无线状态（没有无线的系统、ubus 不可用）当作射频都正常
function ourIface(i) {
	const c = i?.config ?? {}, nets = type(c.network) == 'array' ? c.network : c.network ? [c.network] : [];
	return index(c.ssid ?? '', 'DOTI-') == 0 || length(filter(nets, n => match(n, /^doti[0-9]$/))) > 0;
}
function netState() {
	const o = { down: [], other: [], br: [] };
	let w = null;
	try { w = json(sh(cfg.ubus + ' call network.wireless status 2>/dev/null')); } catch (e) { w = null; }
	if (type(w) == 'object') for (let k in sort(keys(w))) {
		const r = w[k];
		if (r?.disabled === true || r?.up !== false) continue;
		const ifs = r?.interfaces;
		push(type(ifs) != 'array' || length(filter(ifs, ourIface)) > 0 ? o.down : o.other, k);
	}
	o.br = filter(sort(fs.lsdir(cfg.sys + '/sys/class/net') ?? []), n => match(n, /^br-doti[0-9]$/));
	return o;
}
// 和升级前比：升级前好好的、现在不好了的（射频没起来、孩子网桥不见了）；base 没有（老的状态文件）就只看射频
function netWorse(base) {
	const n = netState(), b = base ?? {}, why = [];
	const down = filter(n.down, r => index(b.down ?? [], r) < 0 && index(b.other ?? [], r) < 0);
	if (length(down)) push(why, 'WiFi 没起来（' + join('、', down) + '）');
	const gone = filter(b.br ?? [], x => index(n.br, x) < 0);
	if (length(gone)) push(why, '孩子网络没起来（' + join('、', gone) + '）');
	return join('；', why);
}
// 通过返回 ''，否则返回原因。base：升级前就没起来的射频，体检不看它们
// （没有无线网卡却留着射频配置的、某个射频驱动本来就起不来的路由器，不能因此判新版本坏）。
// 不拿系统时间比：校时（前拨、后拨、没有 RTC）不影响判断。常驻程序活着 = 体检期间亲眼看到状态文件变了至少两次（和体检开始时看到的不同），
// 放行前最近一次变化还要在最近 1 分钟内（体检时间短于 2 分钟时取它的一半；先写了两次、后来卡住的不算）。等多久按睡了几步算（cfg.wait 秒），也不受改时间影响
const HC_FRESH = 60;
// pkgVer：旧包原样留着时（第三方包号和程序号不同），包管理器那边按升级前的包号核对；其余都按 ver 严格核对
function health(ver, base, pkgVer) {
	const steps = max(1, int(cfg.wait * 1000 / cfg.step)), fresh = max(2, int(min(HC_FRESH, cfg.wait / 2) * 1000 / cfg.step));
	const m0 = mtime(cfg.run + '/status.json');
	let why = '', last = m0, changes = 0, at = -1, warned = false;
	for (let i = 0; ; i++) {
		why = '';
		// 试运行期间暂停管控：不认暂停的老主程序（回滚回去的老版本）会照旧建规则表，体检这段时间里也看着删
		if (holdOn() && rulesOn()) { if (!warned) { warned = true; logWarn('试运行期间规则表又出现了（主程序不认暂停），再删掉'); } dropTables(); }
		const m = mtime(cfg.run + '/status.json');
		if (m != last) { last = m; changes++; at = i; }
		if (installed() != (pkgVer ?? ver) || mainVersion() != ver) return '装上的版本不对';   // 装包已经结束，版本不对不会自己变好：不用等
		else if (trim(fs.readfile(cfg.run + '/confirm') ?? '') != ver) why = '新版本没有自检通过';
		else if (changes < 2 || i - at > fresh) why = '常驻程序状态没在更新';
		else why = netWorse(base);
		if (!why || i >= steps) return why;
		sleep(cfg.step);
	}
}
// ---------- 升级失败现场（升级程序自己传，主程序停了或退回老版本也能传上去） ----------
// 记哪项没过、升级前后的网络、装包退出码和最后几行、回滚结果、管控程序在不在跑、规则在不在（是否放开了网络），
// 再带升级程序和一点守护自己的日志（去掉 MAC 和密码）；存 scene.json，传上去前每次报到成功后再试
let net0 = null;   // 这次升级前的网络现状（install / finishPending 设）
// 和主程序 doti.diag 的 scrubLog 一样（升级程序是单文件，抄一份）
function scrub(s) {
	s = '' + (s ?? '');
	s = replace(s, /[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}/g, 'xx:xx:xx:xx:xx:xx');
	s = replace(s, /(key|password|passwd|psk|pw|secret|token|sig)(["']?[ \t]*[=:][ \t]*)("[^"]*"|'[^']*'|[^ \t,;}]+)/gi, (m, k, sep) => k + sep + '***');
	return s;
}
const nl = a => length(a ?? []) ? join('、', a) : '无';
// 数组最后 n 项（老版本 ucode 没有 slice）
function lastN(a, n) { const o = []; for (let i = length(a) > n ? length(a) - n : 0; i < length(a); i++) push(o, a[i]); return o; }
// 这次升级每一步的结果（下载、安装、启动、体检、取旧包、回滚、放开）：{ s, ok, rc?, d?, tail? }。每次开始升级、开机收尾时清空，
// 不带上一次的；装包每一步各留自己的退出码和输出最后几行（去掉 MAC 和密码），新包装失败、回滚装成功不会混成一个结果
let steps = [];
function stepsReset() { steps = []; pkgRc = null; fs.writefile(PKGLOG(), ''); }
// 最多留 16 步：和上一步同名同结果（多轮等待）的合并计次；超了留第一个失败的步骤（没有就留第一步）和最近 15 步
const STEPS_MAX = 16;
function stepNote(s, ok, x) {
	const e = { s, ok: !!ok, ...(x ?? {}) }, l = length(steps) ? steps[length(steps) - 1] : null;
	if (l && l.s == e.s && l.ok == e.ok && e.rc == null && !e.tail) { l.n = (l.n ?? 1) + (e.n ?? 1); if (e.d) l.d = e.d; return; }
	push(steps, e);
	if (length(steps) <= STEPS_MAX) return;
	let f = 0;
	for (let i = 0; i < length(steps); i++) if (!steps[i].ok) { f = i; break; }
	const n = length(steps), k0 = f < n - (STEPS_MAX - 1) ? n - (STEPS_MAX - 1) : n - STEPS_MAX, keep = k0 == n - STEPS_MAX ? [] : [steps[f]];
	for (let i = k0; i < n; i++) push(keep, steps[i]);
	steps = keep;
}
function pkgStep(s, ok) {
	stepNote(s, ok, { rc: pkgRc, tail: map(lastN(filter(split(fs.readfile(PKGLOG()) ?? '', '\n'), x => length(trim(x))), 4), x => scrub(substr(x, 0, 160))) });
}
function stepLines() {
	const out = [];
	for (let x in steps) {
		push(out, sprintf('步骤 %s：%s%s%s%s', x.s, x.ok ? '成功' : '失败', x.n > 1 ? ' ×' + x.n : '', x.rc != null ? '，退出码 ' + x.rc : '', x.d ? '（' + x.d + '）' : ''));
		for (let l in x.tail ?? []) push(out, '  ' + x.s + '输出：' + l);
	}
	return out;
}
function sceneSave(prev, to, res, reason) {
	const n = netState(), age = mtime(cfg.run + '/status.json') ? now() - mtime(cfg.run + '/status.json') : -1;
	const lines = [
		sprintf('升级现场：%s → %s，结果 %s；升级程序 %s，主程序现在 %s%s', prev, to, res, VERSION, curVer() || '?', installed() != mainVersion() ? '（包管理器 ' + (installed() || '?') + '、程序文件 ' + (mainVersion() || '?') + '）' : ''),
		'原因：' + (reason ?? ''),
		sprintf('管控程序状态：%s；管控规则：%s', age < 0 ? '没有状态文件' : age + ' 秒前更新', rulesOn() ? '在' : '不在（网络已放开）'),
		net0 ? sprintf('升级前：用到的射频没起来 %s，没用到的没起来 %s，孩子网桥 %s', nl(net0.down), nl(net0.other), nl(net0.br)) : '升级前：没记',
		sprintf('现在：用到的射频没起来 %s，没用到的没起来 %s，孩子网桥 %s', nl(n.down), nl(n.other), nl(n.br)),
		...(length(steps) ? stepLines() : ['步骤：没走到下载']),
		'—— 日志 ——',
		...map(lastN(filter(split(sh('logread 2>/dev/null | tail -n 400'), '\n'), x => match(x, / doti(-[a-z]+)?(\[[0-9]+\])?: /)), 120), x => scrub(substr(x, 0, 240)))
	];
	const sys = sprintf('闪存剩 %sKB · 内存可用 %sKB', freeKB() ?? '?', memoryKB() ?? '?');
	writeJson(F('scene.json'), { to, at: now(), sent: false, n: 0, body: { trig: 'upgrade', ver: curVer() || prev, hc: { bad: [], opt: [] }, sys, lines } });
}
// 传现场：最多试 3 次（报到成功后各试一次），传上去或试满就不再传
function sceneUp() {
	const sc = readJson(F('scene.json'), null);
	if (type(sc) != 'object' || sc.sent || (sc.n ?? 0) >= 3) return;
	sc.n = (sc.n ?? 0) + 1;
	const r = post('diag', sc.body);
	// 云端暂停接收（stop）：不再传，和「已保存」分开记；没回包、回包不对：留着下次报到后再试
	if (r?.stop) { sc.sent = true; sc.stop = true; log('云端暂停接收升级现场，这份不再传'); }
	else if (r?.ok && r.saved != null) { sc.sent = true; log('升级现场已上传，云端保存 ' + r.saved + ' 行'); }
	else if (r?.ok) { sc.sent = true; log('升级现场已上传（' + length(sc.body?.lines ?? []) + ' 行）'); }
	else log('升级现场没传上（' + (r?.error ?? '连不上云端或回包不对') + '），下次报到后再试');
	writeJson(F('scene.json'), sc);
}

// 坏版本名单：bad.json；写不上时先留在内存（badMem），回滚进等待时随升级状态记进 state.json 的 badTodo（重启后接着补），
// 并随升级结果记进 last.json 的 badTodo，下次能写了再补进名单（badFlush）。
// 判断「装坏过」四处都算，只认确切的版本号，不会连带挡住更高的修复版
let badMem = [];
function badFile() { const b = readJson(F('bad.json'), []); return type(b) == 'array' ? b : []; }
function bad() {
	const b = badFile(), lu = readJson(F('last.json'), null), st = readJson(F('state.json'), null);
	for (let v in [...badMem, ...(type(lu?.badTodo) == 'array' ? lu.badTodo : []), ...(type(st?.badTodo) == 'array' ? st.badTodo : [])]) if (type(v) == 'string' && index(b, v) < 0) push(b, v);
	return b;
}
function markBad(v) {
	const b = badFile();
	if (index(b, v) < 0) push(b, v);
	if (writeJsonSafe(F('bad.json'), b)) { badMem = filter(badMem, x => x != v); return true; }
	if (index(badMem, v) < 0) push(badMem, v);
	uerr('step'); logErr('坏版本 ' + v + ' 没记进名单（闪存满或只读），先记在内存和升级结果里，之后再补');
	return false;
}
function unmarkBad(v) { badMem = filter(badMem, x => x != v); const b = badFile(), i = index(b, v); if (i >= 0) { splice(b, i, 1); writeJsonSafe(F('bad.json'), b); } }
// 写上了返回 true。成功收尾时写不上，调用方留着升级状态，下次收尾再记（不然这次结果补报不了）
function result(prev, to, res, reason) {
	const rec = { prev, to, result: res, reason: reason ?? '', at: now(), sent: false, steps: map(steps, x => ({ s: x.s, ok: x.ok, ...(x.n > 1 ? { n: x.n } : {}), ...(x.rc != null ? { rc: x.rc } : {}), ...(x.d ? { d: x.d } : {}) })), ...(length(badMem) ? { badTodo: badMem } : {}) };
	const ok = writeJsonSafe(F('last.json'), rec);
	if (!ok) { uerr('step'); logErr('升级结果没写上（闪存满或只读）'); }
	if (res == 'ok') fs.unlink(F('half.json'));   // 装好了：半装记录作废
	log(sprintf('升级 %s → %s：%s%s', prev, to, res, reason ? '（' + reason + '）' : ''));
	if (res != 'ok') { try { sceneSave(prev, to, res, reason); sceneUp(); } catch (e) { log('升级现场没记上：' + e); } }
	return ok;
}
// 上次没记进名单的坏版本：能写了就补上，再从升级结果里去掉
function badFlush() {
	const lu = readJson(F('last.json'), null);
	if (type(lu?.badTodo) != 'array' || !length(lu.badTodo)) return;
	const left = filter(lu.badTodo, v => type(v) == 'string' && !markBad(v));
	if (length(left) == length(lu.badTodo)) return;
	if (length(left)) lu.badTodo = left; else delete lu.badTodo;
	if (writeJsonSafe(F('last.json'), lu)) log('补记了上次没写上的坏版本');
}
// 只是射频没起来（没有孩子网络、程序方面的问题）
const wifiOnly = w => w && index(w, 'WiFi 没起来') == 0 && index(w, '；') < 0;
// 旧版本安装包内存里没有、也下不下来（开机时外网可能还没通）：保持放开网络、留着升级状态，每 5 分钟再试，最多 12 次（约 1 小时）
const RB_TRIES = 12, RB_GAP = 300;
// 回滚进等待：没补进名单的坏版本随状态存下（重启后接着补）。状态存不上返回 false，调用方不再等、按不启动收尾
function rbWait(st, why, msg) {
	st.why = why; st.rbNext = now() + RB_GAP; st.steps = steps;
	if (length(badMem)) st.badTodo = [...badMem]; else delete st.badTodo;
	if (!savedState(st)) { logErr('回滚的等待状态没存上（闪存满或只读）'); return false; }
	holdSet('rbwait', RB_GAP + 600);
	log(msg);
	return true;
}
// 回滚的最终结果：写不上就把结果留在升级状态里（done），下次收尾只补写结果，不再装一次
function finalResult(prev, to, res, reason, st) {
	if (result(prev, to, res, reason) || !st) return;
	st.done = { res, reason }; st.rbNext = now() + RB_GAP; st.steps = steps;
	if (length(badMem)) st.badTodo = [...badMem];
	if (savedState(st)) { logErr('回滚结果没写上，留着升级状态，下次只补写结果'); return 'keep'; }
}
// 不启动管控收尾：旧版本没装回、装得不完整、暂停建不起来、等待状态存不上时，保持放开（停掉包脚本可能拉起来的主程序），
// 暂停 1 天（只对现在装着的版本，到期由放开后恢复在暂停中再试运行，体检通过才恢复管控），记失败上报
function noStart(prev, to, why, st) {
	stepNote('放开网络', failOpen());
	holdSet('fail', HOLD_FAIL, mainVersion());
	return finalResult(prev, to, 'fail', why + '，没启动管控，' + openTxt(), st);
}
function rollback(prev, to, why, st) {
	// 包管理器里还是升级前的那个包（第三方包的版本号可能和内容对不上：和升级开始时记下的包版本比）
	const pkgOld = () => installed() == prev || (st?.prevPkg != null && installed() == st.prevPkg);
	// 升级前的程序文件版本（升级前就半装着时不是 prev）：文件和它比才知道这次升级动没动过文件
	const fileOld = st?.prevFile ?? prev;
	// 新版本根本没装上（版本号还是旧的，比如断电在装包前、包管理器一直被占）：不算新版本坏，不记坏版本，以后还能再装
	// 装坏的两形态都记：包管理器装上了（installed != prev），或半装（文件被新版本覆盖、数据库还是旧的，mainVersion != prev）——
	// 后者不记的话云端还会再推同版本、再半装坏一次；断电在装包前（两个都对）才是真的没装上，不记、以后还能再装
	if (!st?.rbTry) {
		uerr('rollback');
		if (!pkgOld() || mainVersion() != fileOld) markBad(to);
		// 这次升级造成了半装（包数据库没变、程序文件变了）：记下这一对版本和半装前的版本，后面补救失败、重试都沿用
		if (pkgOld() && mainVersion() != fileOld && !writeJsonSafe(F('half.json'), { pkg: installed(), file: mainVersion(), prev, at: now() })) { uerr('step'); logErr('半装记录没写上（闪存满或只读）'); }
	}
	holdSet('rollback', HOLD_TRIAL);
	fs.unlink(cfg.run + '/confirm');
	stepNote('放开网络', failOpen());
	// 装包失败时旧版本可能还完整：只重启并体检，不做危险的同版本重装。
	// 断电也可能停在半装状态（文件被新版本覆盖、包管理器数据库还是旧的）：重装同版本是 no-op 修不了文件、
	// 强制重装会撤用户网络（见 pkgInstall），半装记进坏版本名单（见下面的 markBad），等云端推更高修复版自愈。
	const retained = pkgOld();
	// 装包超时被停掉、旧版本已经被动过：先保持放开，5 分钟后再回滚（等包管理器和它的子进程都停下），不在刚杀掉的后面马上装第二次
	if (!retained && st?.pmTimeout && !st.rbTry) {
		delete st.pmTimeout; st.rbTry = 1;
		stepNote('等包管理器停下', true, { d: RB_GAP / 60 + ' 分钟后回滚' });
		if (rbWait(st, why, sprintf('回滚：装包超时被停掉，%s，%d 分钟后再回滚', openTxt(), RB_GAP / 60))) return 'wait';
		return noStart(prev, to, why + '；装包超时、等待状态存不上', st);
	}
	const source = retained ? null : oldPkg(prev, st);
	if (!retained) stepNote('取旧版本安装包', !!source, source ? null : { d: '内存里没有、重新下载也没成功' });
	if (!retained && !source) {
		if (st && (st.rbTry ?? 0) < RB_TRIES) {
			st.rbTry = (st.rbTry ?? 0) + 1;
			if (rbWait(st, why, sprintf('回滚：旧版本 %s 的安装包下不下来，%s，%d 分钟后再试（第 %d 次）', prev, openTxt(), RB_GAP / 60, st.rbTry))) return 'wait';
		}
		// 坏版本还装着：暂停管控 1 天，只对这个版本有效（装上修复版就不再挡），期间看门狗、放开后恢复都不拉起它
		return noStart(prev, to, why + '；旧版本安装包内存里没有、重新下载也没成功，没法回滚', st);
	}
	const restored = retained || pkgInstall(source, prev);
	if (retained) stepNote('装回旧版本', true, { d: '旧版本没动，未重装' }); else pkgStep('装回旧版本', restored);
	// 装回旧版本也超时被停掉：不启动没装完的程序，保持放开，5 分钟后再回滚（内存里的旧包留着）
	if (!restored && pkgTimeout && st && (st.rbTry ?? 0) < RB_TRIES) {
		st.rbTry = (st.rbTry ?? 0) + 1;
		if (rbWait(st, why, sprintf('回滚：装回旧版本超时被停掉，%s，%d 分钟后再试', openTxt(), RB_GAP / 60))) return 'wait';
	}
	// 启动前三样都要对：旧版本装上了（包管理器返回成功、版本号也对）、暂停管控建起来了；任何一样不对都不启动
	if (!restored) return noStart(prev, to, why + '；' + (pkgTimeout ? '装回旧版本超时' : '装回旧版本失败'), st);
	// 旧包原样留着：包号可能是第三方的（和升级前记下的比）；真重装过旧包：包号必须就是 prev
	const keptPkg = retained && st?.prevPkg != null && installed() == st.prevPkg ? st.prevPkg : null;
	if (retained ? !pkgOld() : installed() != prev) return noStart(prev, to, why + '；装回旧版本后版本号不对（现在是 ' + (installed() || '?') + '）', st);
	if (!holdSet('rollback', HOLD_TRIAL)) return noStart(prev, to, why + '；暂停管控的标记写不上', st);
	stepNote('启动管控', mainStart() == 0);
	const w = health(prev, st?.net0, keptPkg);
	stepNote('回滚后体检', !w, w ? { d: w } : null);
	if (retained) why += '；未重装原版本，仅尝试恢复服务';
	// 回滚后只是 WiFi 还没起来：管控程序自己是好的，停掉它也救不了 WiFi，照常运行；
	// 升级时也是 WiFi 的问题，就是这台路由器无线本身的问题、和新版本无关，不记坏版本（下次还能再升）
	if (wifiOnly(w)) {
		if (index(why, 'WiFi 没起来') >= 0) unmarkBad(to);
		holdClear();
		return finalResult(prev, to, 'rollback', why + '；回滚后' + w + '，管控照常运行', st);
	}
	// 回滚了还不正常：保持放开，等报到报上去。装着的已经是旧版本：放开后恢复过 30 分钟再试着启动；
	// 半装（包管理器是旧的、文件已是新版本）：暂停 1 天，只对现在文件里的版本，到期在暂停中再试运行，不直接拉起
	if (w) stepNote('放开网络', failOpen());
	if (w && mainVersion() != prev) holdSet('fail', HOLD_FAIL, mainVersion()); else holdClear();
	return finalResult(prev, to, w ? 'fail' : 'rollback', why + (w ? '；回滚后仍不正常：' + w + '，' + openTxt() : ''), st);
}

// ---------- 安装 ----------
// 这个目标该不该装：主程序的包、有这个包管理器格式的包、比已装的高（只往高版本升，不按云端降级；装坏了按记下的下载信息退回旧版本）、
// 没记成坏版本、不低于云端给过的最低版本、不低于它自己声明的最低版本
// whyNot 返回不该装的原因（该装返回空串）
function whyNot(o) {
	if (!o) return '升级信息验签不过';
	if (o.pkg != PKG) return '不是主程序的包';
	if (!pkgOf(o)) return '这个版本没有 ' + ext() + ' 包';
	if (o.version == curVer()) return '已经是目标版本，未重装；需要修复时请使用不同版本的修复包';
	if (vcmp(o.version, curVer()) < 0) return '比已装的版本低（只往高版本升）';
	// 第三方包的包号正好等于目标：包管理器会拒绝同号安装，在下载、停管控之前就挡住，等更高的版本
	if (o.version == installed() && installed() != curVer()) return '包管理器里已经是这个版本号（第三方软件源的包），同号不重装，等更高版本';
	if (index(bad(), o.version) >= 0) return '这个版本之前装坏过';
	if (vcmp(o.version, fs.readfile(F('floor')) ?? '0') < 0) return '低于最低版本';
	if (o.minVersion && vcmp(o.version, o.minVersion) < 0) return '低于它自己给的最低版本 ' + o.minVersion;   // 所有安装入口都查（遗留、手动排进的待装也算）
	return '';
}
function wanted(o) { return whyNot(o) == ''; }
function haveCurrent() { return !!curInfo(); }
// 调用前 pending.json 里是云端给的签名升级信息原样：装好后记成当前版本的下载信息
function install(o) {
	if (fs.stat(F('state.json'))) { log('上次升级尚未收尾，先不开始新的升级'); return; }
	stepsReset();
	const w0 = whyNot(o);
	if (w0) { log('不装 ' + o.version + '：' + w0); return; }
	const prev = curVer(), prevPkg = installed(), prevFile = mainVersion(), p = pkgOf(o), raw = readJson(F('pending.json'), null), rawCur = readJson(F('cur-info.json'), null);
	if (o.version == prev) { log('已经是目标版本，未重装；需要修复时请使用不同版本的修复包'); return; }
	// 半装着开始补救、还没有半装记录（2.3.1 以前留下的，靠上次结果认出来的）：先落成记录，这次补救失败覆盖了上次结果也还认得出
	if (prevFile && prevFile != prev && !halfOf()) writeJsonSafe(F('half.json'), { pkg: prevPkg, file: prevFile, prev, at: now() });
	if (!p) { log('这个版本没有 ' + ext() + ' 包，先不升级'); return; }
	const ci = curInfo(prev), op = ci ? pkgOf(ci) : null;
	if (!op) { log('没有当前版本的下载信息，先不升级（升了没法回滚），等下次报到取回'); return; }
	const need = 3 * p.size / 1024 + 64, free = freeKB();
	if (free == null) { uerr('fail'); result(prev, o.version, 'fail', '无法确认闪存剩余空间'); return; }
	if (free < need) { uerr('fail'); result(prev, o.version, 'fail', sprintf('闪存空间不够：剩余 %.0f KB，需要 %.0f KB', free, need)); return; }
	// 新旧两个安装包都放内存（/tmp）
	const tmpFree = freeKB(cfg.tmp), mem = memoryKB(), room = 4096 + 2 * (p.size + op.size) / 1024;
	if (tmpFree == null || mem == null || tmpFree < room || mem < room) { uerr('fail'); result(prev, o.version, 'fail', '临时目录或可用内存不够放新旧两个安装包'); return; }
	const f = newFile();
	const gotNew = download(o, f, p), gotOld = gotNew && download(ci, ramPkg(), op);
	stepNote('下载新版本', gotNew);
	if (gotNew) stepNote('下载旧版本（回滚用）', gotOld);
	if (!gotOld) {
		fs.unlink(f); fs.unlink(ramPkg());
		const d = readJson(F('dlfail.json'), {}), n = (d.ver == o.version ? d.n ?? 0 : 0) + 1;
		const what = gotNew ? '当前版本（回滚用）的安装包' : '新版本安装包';
		if (n <= length(DL_RETRY)) { writeJson(F('dlfail.json'), { ver: o.version, n, next: now() + int(DL_RETRY[n - 1] * (0.7 + rnd() * 0.6)) }); log(sprintf('%s所有下载源都失败（第 %d 次），稍后再试', what, n)); return 'retry'; }
		fs.unlink(F('dlfail.json'));
		uerr('dl');
		result(prev, o.version, 'fail', what + '所有下载源都失败或校验不对'); return;
	}
	fs.unlink(F('dlfail.json'));
	// 旧版本的签名下载信息（cur）也存进状态：成功收尾途中断电、cur-info 已换成新版本时，回滚还能按它下载旧版本
	const t0 = now(), st = { prev, ...(prevPkg != prev ? { prevPkg } : {}), ...(prevFile && prevFile != prev ? { prevFile } : {}), to: o.version, at: t0, phase: 'installing', ram: { version: prev, size: op.size, sha256: op.sha256 }, ...(type(raw) == 'object' ? { tgt: raw } : {}), ...(type(rawCur) == 'object' ? { cur: rawCur } : {}) };
	st.net0 = net0 = netState();
	if (length(st.net0.down) || length(st.net0.other)) log('升级前就没起来的射频：' + join('、', [...st.net0.down, ...st.net0.other]) + '（体检不看它们）');
	if (!savedState(st)) { uerr('fail'); fs.unlink(f); fs.unlink(ramPkg()); fs.unlink(F('state.json')); result(prev, o.version, 'fail', '写不了升级状态文件（闪存满或只读）'); return; }
	system('sync');
	// 暂停标记是开始升级的前提：写不上（闪存满、只读）就不动现网，旧版本照常运行
	if (!holdSet('upgrade', HOLD_TRIAL)) { uerr('fail'); fs.unlink(f); fs.unlink(ramPkg()); fs.unlink(F('state.json')); result(prev, o.version, 'fail', '暂停管控的标记写不上（闪存满或只读），不开始升级，旧版本照常运行'); return; }
	fs.unlink(cfg.run + '/confirm');
	log(sprintf('开始升级 %s → %s（先停管控、放开网络）', prev, o.version));
	stepNote('放开网络', failOpen());
	const added = pkgInstall(f, o.version);
	pkgStep('安装新版本', added);
	if (!added && pkgTimeout) st.pmTimeout = true;
	// 装包没成功：不启动（装了一半的程序不进试运行），直接回滚；装上了先续暂停（装包可能很久），续不上也不启动新版本
	let why = added ? '' : pkgTimeout ? '软件包安装超时' : '软件包安装失败';
	if (added && !holdSet('upgrade', HOLD_TRIAL)) why = '暂停管控的标记写不上，不启动新版本';
	if (!why) {
		stepNote('启动管控', mainStart() == 0);
		why = health(o.version, st.net0);
		stepNote('体检', !why, why ? { d: why } : null);
	}
	if (why) { if (index(['wait', 'keep'], rollback(prev, o.version, why, st)) >= 0) { fs.unlink(f); return; } }
	// 先记结果再换下载信息：中途断电时收尾还能按旧版本信息回滚；结果写不上就留着升级状态，下次收尾再记、再补报
	else if (!result(prev, o.version, 'ok')) { holdClear(); fs.unlink(f); fs.unlink(ramPkg()); logErr('升级结果没写上，留着升级状态，下次收尾再记'); return; }
	else { saveCurInfo(st.tgt); holdClear(); }
	fs.unlink(f); fs.unlink(ramPkg()); fs.unlink(F('state.json'));
}
// 断电收尾
// 升级状态文件坏了：不知道从哪个版本升到哪个版本，不能当成没在升级、也不能清了再装。看现在装着的版本：
// 试运行体检通过就照常运行；不过就放开网络、暂停管控（只对这个版本），记失败上报，等修复版
function badState() {
	const v = curVer();
	log('升级状态文件坏了：先体检现在装着的 ' + v);
	if (!holdSet('upgrade', HOLD_TRIAL)) {
		failOpen();
		result('?', v, 'fail', '升级状态文件坏了，暂停管控的标记也写不上，没启动管控，' + openTxt());
		return;
	}
	mainStart();
	const why = health(v, netState());
	if (!why) { holdClear(); log('升级状态文件坏了，现在装着的 ' + v + ' 体检正常，照常运行'); return; }
	failOpen();
	holdSet('fail', HOLD_FAIL, mainVersion());
	result('?', v, 'fail', '升级状态文件坏了，现在装着的版本体检不过（' + why + '），不知道该回滚到哪个版本，' + openTxt());
}
// 升级状态的必需字段：从哪个版本到哪个版本（各版本升级程序写的都有）
const stOk = o => isVer(o.prev) && isVer(o.to);
function finishPending() {
	badFlush();
	const st = readKey(F('state.json'), stOk);
	if (!st) { if (badSeen[F('state.json')]) { delete badSeen[F('state.json')]; stepsReset(); badState(); dropOldPkgs(); } return; }
	stepsReset();
	if (type(st.steps) == 'array') for (let x in st.steps) if (type(x) == 'object') stepNote(x.s, x.ok, { ...(x.n > 1 ? { n: x.n } : {}), ...(x.rc != null ? { rc: x.rc } : {}), ...(x.d ? { d: x.d } : {}), ...(x.tail ? { tail: x.tail } : {}) });   // 进等待前那一轮的步骤接着记
	stepNote('开机收尾', true, { d: st.done ? '补写回滚结果' : st.rbTry ? '回滚等旧版本安装包（第 ' + st.rbTry + ' 次）' : st.phase ?? '' });
	net0 = st.net0;
	// 进等待前没补进名单的坏版本：接着补（写不上的留在内存，随这次的结果记进 last.json）
	if (type(st.badTodo) == 'array') for (let v in st.badTodo) if (type(v) == 'string') { if (index(badMem, v) < 0) push(badMem, v); markBad(v); }
	if (type(st.done) == 'object') {   // 回滚已经做完、只是结果没写上：只补写结果
		if (!result(st.prev, st.to, st.done.res, st.done.reason)) { st.rbNext = now() + RB_GAP; savedState(st); return; }
	} else if (st.rbTry) {   // 回滚在等旧版本安装包：到点再试，不重新体检；等的时候暂停管控（重启过、过了有效期就续上）
		// 下次重试时间离现在比一个间隔还远（时间往回调过）：按现在重算，不会一直等下去
		if ((st.rbNext ?? 0) - now() > RB_GAP) { st.rbNext = now() + RB_GAP; savedState(st); log('回滚重试时间不对（系统时间改过），按现在重算'); }
		if (now() < (st.rbNext ?? 0)) { if (!holdOn()) holdSet('rbwait', st.rbNext - now() + 600); return; }
		if (index(['wait', 'keep'], rollback(st.prev, st.to, st.why ?? '新版本有问题', st)) >= 0) return;
	} else if (st.phase == 'prepared' && (installed() == st.prev || (st.prevPkg != null && installed() == st.prevPkg))) {
		log(sprintf('上次升级 %s → %s 没收尾，先体检', st.prev, st.to));
		result(st.prev, st.to, 'fail', '升级准备阶段中断，旧版本未开始替换');
	} else {
		log(sprintf('上次升级 %s → %s 没收尾，先体检', st.prev, st.to));
		// 开机时主程序可能已经下发了规则：见到暂停就自己撤掉、只试运行；暂停标记写不上就不体检，按装坏回滚（回滚里也建不起暂停就不启动）
		const why = holdSet('upgrade', HOLD_TRIAL) ? health(st.to, st.net0) : '暂停管控的标记写不上';
		stepNote('体检', !why, why ? { d: why } : null);
		if (why) { if (index(['wait', 'keep'], rollback(st.prev, st.to, '上次没装完：' + why, st)) >= 0) return; }
		else if (!result(st.prev, st.to, 'ok')) { holdClear(); logErr('升级结果没写上，留着升级状态，下次收尾再记'); return; }
		else { saveCurInfo(st.tgt); holdClear(); }
	}
	fs.unlink(newFile()); fs.unlink(ramPkg()); fs.unlink(F('state.json'));
	// 这次升级的目标已有结果（成功、回滚或失败）：同一目标的待装就此作废，不再拿它装第二次；云端还给、又没记坏的，下次报到重新排
	const pd = signed(readKey(F('pending.json')));
	if (pd && pd.version == st.to) fs.unlink(F('pending.json'));
	dropOldPkgs();
}

function inWindow(t) { const lt = localtime(t ?? now()); return lt.hour >= 2 && lt.hour < 6; }
// 开机补装标记（内存里，重启路由器就没了）：开机前错过了凌晨窗口，这次开机领到的新版本不等凌晨、马上装；装过或没有待装的就清掉
const lateF = () => cfg.run + '/upd.late';
// 处理云端给的目标版本：只记成待装（和最低版本），装不装由 tryPending 决定
function plan(target) {
	const o = signed(target);
	if (!o || o.pkg != PKG) return;
	const floor = fs.readfile(F('floor')) ?? '0';
	// 目标比它自己给的最低版本还低：内容矛盾，不接；最低版本记不上：这次任务不接（不然低于最低版本的也可能装上）
	if (o.minVersion && vcmp(o.version, o.minVersion) < 0) { fs.unlink(F('pending.json')); logErr(sprintf('云端给的 %s 低于它自己给的最低版本 %s，不接', o.version, o.minVersion)); return; }
	if (o.minVersion && vcmp(o.minVersion, floor) > 0 && !writeSafe(F('floor'), o.minVersion)) { fs.unlink(F('pending.json')); uerr('step'); logErr('最低版本 ' + o.minVersion + ' 没记上（闪存满或只读），这次不接'); return; }
	const w = whyNot(o);
	if (w) { fs.unlink(F('pending.json')); if (o.version != curVer()) log(sprintf('云端给的 %s 先不升级：%s', o.version, w)); return; }
	if (!writeJsonSafe(F('pending.json'), target)) { fs.unlink(F('pending.json')); uerr('step'); logErr('待装的 ' + o.version + ' 没记上（闪存满或只读），下次报到再排'); }
}
// 唯一的安装入口（调用方拿着锁）：有没收尾的升级先不装；重读待装、统一核对，不该装的丢掉；
// 下载失败后的等待所有入口共用；now = 马上检查升级 / 命令行装：可以不等凌晨窗口，但不跳过下载失败的等待；
// 有开机补装标记时也不等凌晨窗口
function tryPending(now_) {
	const p = readKey(F('pending.json'));
	if (!p) { fs.unlink(lateF()); return; }
	if (fs.stat(F('state.json'))) return log('上次升级尚未收尾，先不开始新的升级');
	const o = signed(p);
	const w = whyNot(o);
	if (w) { fs.unlink(F('pending.json')); log((o ? '待装的 ' + o.version + ' 不装：' : '待装的不装：') + w); return; }
	const d = readJson(F('dlfail.json'), null);
	// 等的时间超过最长的退避（时间往回调过）：不再等
	if (type(d) == 'object' && d.ver == o.version && now() < (d.next ?? 0) && d.next - now() <= DL_RETRY[length(DL_RETRY) - 1] * 1.3) return logDebug(sprintf('待装 %s：下载失败后等到 %d 再试', o.version, d.next));
	if (!now_ && o.urgent !== true && !inWindow() && !fs.stat(lateF())) return;
	if (install(o) != 'retry') { fs.unlink(F('pending.json')); fs.unlink(lateF()); }
}
// 记下当前版本的下载信息（回滚时按它下载旧版本）
function keepCurrent(c) {
	const o = signed(c);
	if (!o || o.pkg != PKG || !pkgOf(o) || o.version != curVer() || haveCurrent()) return;
	// 升级没收尾（回滚还在等旧版本安装包）时装着的是新版本：这时记它的下载信息会把回滚要用的旧版本信息盖掉
	if (fs.stat(F('state.json'))) return;
	saveCurInfo(c);
	log('已记下当前版本的下载信息（回滚用）');
}

// ---------- 自己的两份副本 ----------
function slotDir(s) { return F('slot-' + s); }
function selfUpdate(u) {
	const o = signed(u);
	// 只往高版本换，不自动降级：云端发布的升级程序比自己旧时（测试装了新版、发布退回旧版）不换，免得缺 usign 的系统被换回没有自带验签的版本、从此升不上来。
	// 新副本起不来由启动器换回旧副本；新版本有问题就发更高的修复版
	if (!o || o.pkg != UPKG || vcmp(o.version, VERSION) <= 0) return false;
	// 上次换上这个版本没起来、被换回了现在这份：同一版本先不再换（不然每次报到都下载、切换、再被换回）
	const last = readJson(F('selfup.json'), null);
	// 只挡 7 天：退回出厂副本也可能是别的原因（主程序看升级程序久不报到会删 active），不能永远不换
	if (last?.to == o.version && last.to != VERSION && now() - (last.at ?? 0) < 7 * 86400) { logDebug('升级程序 ' + o.version + ' 上次换上去没起来，7 天内不再换'); return false; }
	const act = trim(fs.readfile(F('active')) ?? ''), other = act == 'a' ? 'b' : 'a';
	fs.mkdir(slotDir(other), 0700);
	const f = slotDir(other) + '/doti-update.uc';
	// 往以前记过「起不来」的槽里放新副本：那条记录说的是旧内容，清掉（不然新副本起不来时会直接退回出厂副本）
	if (trim(fs.readfile(F('bad-slot')) ?? '') == other) fs.unlink(F('bad-slot'));
	if (!download(o, f)) { uerr('self'); log('取升级程序新副本失败'); return false; }
	if (system(sprintf('%s -S %s selftest >/dev/null 2>&1', cfg.ucode, shq(f))) != 0) { fs.unlink(f); uerr('self'); log('升级程序新副本自检不过，不用'); return false; }
	// 切槽后核对 active 确实指向新副本：写不上就不切（删掉新副本），也不记「重启生效」
	if (!writeSafe(F('active'), other) || trim(fs.readfile(F('active')) ?? '') != other) {
		fs.unlink(f); if (act) writeSafe(F('active'), act); else fs.unlink(F('active')); uerr('self'); logErr('升级程序新副本切换没写上（闪存满或只读），不换'); return false;
	}
	// 换副本的结果下次报到时报（新副本起来了就是成功；起不来被启动器换回旧副本，旧副本报失败）
	writeJson(F('selfup.json'), { 'from': VERSION, to: o.version, at: now(), sent: false });
	log(sprintf('升级程序 %s → %s，重启生效', VERSION, o.version));
	return true;
}
// 上次换副本的结果（还没报过的）：现在跑的就是新版本算成功，否则是新副本起不来、换回来了
function selfResult() {
	const x = readJson(F('selfup.json'), null);
	if (type(x) != 'object' || x.sent || !x.to) return null;
	const ok = x.to == VERSION;
	return { 'from': x.from, to: x.to, result: ok ? 'ok' : 'fail', reason: ok ? '' : '新副本起不来，换回 ' + VERSION, at: x.at };
}

// ---------- 每日报到 ----------
function slot(id) {
	let h = 0x811c9dc5;
	for (let i = 0; i < length(id); i++) { h ^= ord(id, i); h = (h * 0x01000193) & M32; }
	return 7200 + (h % 240) * 60 + ((h >> 8) % 60);
}
// 交给主程序的部分写进收件箱
function inbox(r) {
	const x = { now: r.now };
	for (let k in ['member', 'joins', 'removes', 'wipe', 'noBackup', 'remote']) if (r[k] != null) x[k] = r[k];
	// 远程管理总开关（remote）只在变了时交：省得天天写收件箱、天天让主程序重读配置
	if (r.remote != null && (readJson(cfg.etc + '/remote.json', null)?.on === true) == !!r.remote) delete x.remote;
	if (length(keys(x)) == 1) return;
	fs.mkdir(cfg.run, 0700); fs.mkdir(cfg.run + '/inbox', 0700);
	writeJson(cfg.run + '/inbox/checkin-' + r.now + '.json', x);
	const g = +(fs.readfile(cfg.run + '/gen') ?? 0) + 1;
	fs.writefile(cfg.run + '/gen.tmp', '' + g); fs.rename(cfg.run + '/gen.tmp', cfg.run + '/gen');
}

// 心跳：和升级直接相关、格式定下来不再变的几项——主程序的数据包多久没更新（-1 = 没有）、看门狗今天放开网络 / 重启管控几次、自己出的错
const REPORT_MAX = 16384;
function heartbeat() {
	const rs = fs.stat(cfg.run + '/report.json'), w = readJson(cfg.run + '/watchdog.json', null), ue = readJson(F('uerr.json'), null);
	return { mainAge: rs ? max(0, now() - rs.mtime) : -1, wd: { day: w?.day ?? '', open: w?.o ?? 0, restart: w?.n ?? 0 }, uerr: type(ue) == 'object' ? ue : {} };
}
// 主程序准备的数据包（业务数据、运行错误）：原样带上，不看内容；超过 16KB 不带，只报大小
function report() {
	const rs = fs.stat(cfg.run + '/report.json');
	if (!rs) return {};
	if (rs.size > REPORT_MAX) return { reportBig: rs.size };
	const r = readJson(cfg.run + '/report.json', null);
	return type(r) == 'object' ? { report: r } : { reportBad: true };
}
// 上次报到云端回的错误（LIMIT：两次报到不到 60 秒，云端不收）
let lastErr = null;
function checkin() {
	const id = identity();
	lastErr = null;
	if (!id.registered) return null;
	const last = readJson(F('last.json'), null);
	let hb = null, rp = {};
	try { hb = heartbeat(); } catch (e) { hb = null; }
	try { rp = report(); } catch (e) { rp = {}; }
	const su = selfResult();
	// 业务数据（绑定、孩子网络、服务期、系统环境、绑定前诊断、每天计数、运行错误）都在主程序的数据包里
	const r = post('checkin', { version: curVer(), updater: VERSION, lastUpgrade: last && !last.sent ? { 'from': last.prev, to: last.to, result: last.result, reason: last.reason, at: last.at } : null,
		...(su ? { lastUpgradeSelf: su } : {}), haveCurrent: haveCurrent(), ...(hb ? { hb } : {}), ...rp });
	lastErr = r?.error ?? null;
	if (!r?.ok && r?.error != 'LIMIT' && r?.error != 'CLOCK') uerr('ck');
	if (r?.error == 'LIMIT') log('报到太勤：离上次报到不到 60 秒，云端这次不收，过一分钟再报');
	if (r?.error == 'CLOCK') { clockFix(r.now); return null; }
	if (r?.error == 'NOT_REGISTERED') { fs.mkdir(cfg.run, 0700); fs.writefile(cfg.run + '/unregistered.now', '' + now()); log('云端没有这台的记录，通知主程序重新登记'); return null; }
	if (!r?.ok) return null;
	clockFix(r.now);
	writeJson(F('checkin.json'), { at: now(), day: today(now()), ok: true });
	if (last && !last.sent) { last.sent = true; writeJson(F('last.json'), last); }
	if (su) { const x = readJson(F('selfup.json'), {}); x.sent = true; writeJson(F('selfup.json'), x); }
	inbox(r);
	log('每日报到成功');
	return r;
}

// 报到并处理回包
// now_：马上检查升级的新请求（拿到新版本立即装，不等凌晨窗口）
// 这个进程是不是常驻进程：常驻报到时当场换副本；单独报到（doti-update checkin）换不了副本，要交接给常驻
let inDaemon = false;
function checkinAndAct(now_) {
	if (!lock()) return null;
	fs.mkdir(cfg.dir, 0700);
	finishPending();
	dropOldPkgs();
	const r = checkin();
	if (r) {
		try { sceneUp(); } catch (e) {}
		if (r.current) keepCurrent(r.current);
		if (r.target) plan(r.target); else fs.unlink(F('pending.json'));
		// 同一回包里还有升级程序新副本要换：先不装（先换升级程序，主程序由新副本装）。
		// 单独报到（主程序新版本第一次自检后让升级程序报一次）换不了副本：把这次的新副本连同它对应的待装版本交接给常驻进程，
		// 常驻装待装前先换、只用一次。每次报到先废掉旧交接；写不上就不交接（常驻按原规则装主程序），不会拿旧回包的副本去换
		fs.unlink(F('updoffer.json'));
		const pd = !inDaemon && r.updater ? signed(readKey(F('pending.json'))) : null;
		if (pd && !writeJsonSafe(F('updoffer.json'), { u: r.updater, ver: pd.version })) { fs.unlink(F('updoffer.json')); logErr('升级程序新副本的交接没写上，主程序照原规则装'); }
		if (!r.updater) tryPending(now_);
	}
	unlock();
	return r;
}

// 常驻进程
// 看门狗：限速规则还在、管控程序的状态 10 分钟（按开机时长算，不怕校时跳变）没更新 → 卡住了：放开网络，再重启管控（一天最多 3 次，
// 再卡就一直放开，等报到报上去、发新版本修）。记录放内存（/tmp/doti/watchdog.json），重启路由器就清零
// 暂停管控期间不重启、不计卡住；规则表又出现了（被别的程序或不认暂停的主程序建回来）就再删掉
const WD_STALE = 600, WD_RESTARTS = 3;
function watchdog() {
	const h = holdOn();
	if (h) {
		if (rulesOn()) { logWarn('暂停管控期间（' + (HOLD_WHY[h.why] ?? h.why) + '）规则表又出现了，再删掉'); dropTables(); }
		return !h.due;   // 到期的回滚不了：交给放开后恢复再试运行
	}
	const f = cfg.run + '/watchdog.json', r0 = readJson(f, null), w = type(r0) == 'object' ? r0 : {}, up = uptime(), m = mtime(cfg.run + '/status.json'), day = today(now());
	if (w.day != day) { w.day = day; w.n = 0; w.o = 0; w.r = 0; }
	// 规则在、状态文件一直没有（主程序建了表、写第一份状态前卡住）也算卡住：从看到这样起算 10 分钟
	if (!rulesOn()) { w.m = m; w.since = up; writeJson(f, w); return; }
	if (m != w.m) { w.m = m; w.since = up; writeJson(f, w); return; }
	if (up - (w.since ?? up) < WD_STALE) { writeJson(f, w); return; }
	failOpen();
	w.o = (w.o ?? 0) + 1;   // 今天放开网络几次（随心跳报）
	log(sprintf('管控程序 %d 分钟没动静，已停管控，%s', int((up - w.since) / 60), openTxt()));
	w.since = up;
	// 先写再重启：主程序启动时看这里的次数，分清是看门狗重启（卡住）还是自己崩溃
	if (w.n < WD_RESTARTS) { w.n++; writeJson(f, w); mainStart(); log(sprintf('重启管控（今天第 %d 次）', w.n)); }
	writeJson(f, w);
	return true;   // 这一圈动过了：recover 这圈不再动
}

// 马上检查升级（云端经门铃让主程序写 upd.now，内容是管理员发起的时间）：没处理过的就马上报到，拿到新版本立即装（不等凌晨窗口）；
// 报到成功才算处理过（记 updnow.json），失败照常退避重试
const nowFlag = () => trim(fs.readfile(cfg.run + '/upd.now') ?? '');
const nowSeen = () => '' + (readJson(F('updnow.json'), null)?.v ?? '');
const nowWanted = () => { const v = nowFlag(); return v != '' && v != nowSeen(); };

// 装好后的报到节奏（按装好多久）：5、15、30 分钟各一次；第 1 天每小时；第 2–7 天每 2 小时；第 2 周每 6 小时；
// 之后只有每天凌晨那次（另算，一直都在）。间隔加 ±10% 随机。装好的时间记在 installed-at（{ id, at }），身份变了（重装、解除绑定）从头算；
// 第一次记时用设备身份文件的时间（主程序登记成功时写的；老设备升级上来不会从头加报）。
// 时钟没对过（早于 2024 年）时：新装的按开机时长算，以前记过的这段时间不加报（只靠每天那次和开机补报）
const RAMP_FIRST = [300, 900, 1800], CLOCK_MIN = 1704067200;
// 开机前错过了最近一次凌晨窗口：上次报到成功早于最近一个已经开始的凌晨 2 点。现在在窗口里不算（照常每日报到、照常装）；
// 时钟没对过、没报到过的不判断
function missedWindow(prev, t) {
	if (!prev || t < CLOCK_MIN || inWindow(t)) return false;
	const lt = localtime(t), sec = lt.hour * 3600 + lt.min * 60 + lt.sec;
	return prev < t - sec + 7200 - (sec < 7200 ? 86400 : 0);
}
function rampGap(a) { return a < 86400 ? 3600 : a < 7 * 86400 ? 7200 : a < 14 * 86400 ? 21600 : 0; }
let ramp = { id: null, up0: null, last: null, jit: 1 };
// 装好多久（秒）；算不出来回 null
function installAge(id) {
	if (!id) return null;
	const t = now(), clockOk = t >= CLOCK_MIN, up = uptime();
	let f = readJson(F('installed-at'), null);
	if (ramp.id != id) {
		ramp = { id, up0: null, last: null, jit: 1 };
		const ck = readJson(F('checkin.json'), null);
		if (f?.id == id && f.at && clockOk && ck?.at >= f.at) ramp.last = ck.at - f.at;   // 重启后接着上次的节奏
	}
	if (f?.id != id) {
		const im = mtime(cfg.etc + '/identity.json');
		f = { id, at: clockOk ? (im >= CLOCK_MIN && im < t ? im : t) : 0 };
		writeJson(F('installed-at'), f);
		if (!clockOk) ramp.up0 = up;
	}
	if (clockOk) {
		if (!f.at || f.at > t) {
			f.at = t - (ramp.up0 != null ? up - ramp.up0 : 0);
			writeJson(F('installed-at'), f);
		}
		return t - f.at;
	}
	return ramp.up0 != null ? up - ramp.up0 : null;
}
// 这时候该不该按节奏加报一次（a：装好多久）
function rampDue(a) {
	if (a == null || a >= 14 * 86400) return false;
	for (let x in RAMP_FIRST) if (a >= x && (ramp.last == null || ramp.last < x)) return true;
	const g = rampGap(a);
	return a >= 1800 && g > 0 && (ramp.last == null || a - ramp.last >= g * ramp.jit);
}
// 一圈里的每一步单独兜住：出任何错只记日志（同样的错 10 分钟一次），放掉锁，常驻进程不退出，下一圈照常
let stepErr = '', stepErrAt = 0;
function guard(name, fn) {
	try { return fn(); }
	catch (e) {
		if (held) unlock();
		// 装到一半出的错：照断电收尾那样体检、不行就回滚
		if (fs.stat(F('state.json')) && lock()) { try { finishPending(); } catch (x) { failOpen(); } unlock(); }
		const s = name + '：' + e;
		if (s != stepErr || time() - stepErrAt >= 600) { stepErr = s; stepErrAt = time(); uerr('step'); log('出错了（' + s + '），下一圈再试'); }
		return null;
	}
}

// 放开网络后自己恢复：升级失败、回滚也不正常时会停掉管控、删掉规则，看门狗只管「规则还在却卡住」，管不到这种情况，
// 以前要重启路由器才恢复。管控服务是启用的（卸载、手动禁用的不管）、没在升级、没暂停管控、规则不在、放开已超过 30 分钟
// （从放开时算；没有放开记录的按开机时长）、状态 30 分钟没更新 → 重新启动管控。和看门狗共用每天 3 次的重启额度
// （watchdog.json 的 n；r 是其中放开后恢复的次数），两次至少隔 30 分钟（按开机时长）。记录放内存，重启路由器就清零。
// 回滚不了的暂停到期了（装着的还是那个坏版本）先处理：不看规则和状态（暂停中主程序照常写状态），不直接恢复管控，
// 只让它在暂停中再试运行一次，体检通过才解除；不过就继续放开、再暂停 1 天。暂停标记写不上就不启动
const RC_WAIT = 1800;
// 占一次重启额度：今天已满或离上次不到 30 分钟返回 null
function rcTake(up, t) {
	const f = cfg.run + '/watchdog.json', r0 = readJson(f, null), w = type(r0) == 'object' ? r0 : {}, day = today(t);
	if (w.day != day) { w.day = day; w.n = 0; w.o = 0; w.r = 0; }
	const ra = isNum(w.ra) && w.ra <= up ? w.ra : null;
	if ((w.n ?? 0) >= WD_RESTARTS || (ra != null && up - ra < RC_WAIT)) {
		logDebug(sprintf('放开后恢复：今天已经 %d 次（含看门狗重启）/ 上次 %s，不动', w.n ?? 0, ra != null ? int(up - ra) + ' 秒前' : '没有'));
		return null;
	}
	w.n = (w.n ?? 0) + 1; w.r = (w.r ?? 0) + 1; w.ra = up; writeJson(f, w);
	return w;
}
function recover() {
	if (fs.stat(F('state.json'))) return logDebug('放开后恢复：正在升级（state.json 在），不动');
	const hf = holdOn(), enabled = () => system(sprintf('%s enabled >/dev/null 2>&1', shq(cfg.initd))) == 0;
	const up = uptime(), op = readJson(cfg.run + '/open.json', null), since = isNum(op?.up) && op.up <= up ? op.up : 0;
	if (hf?.due) {
		if (up - since < RC_WAIT) return logDebug(sprintf('放开后恢复：回滚不了的暂停到期了，%s %d 秒，不到 %d 秒不试运行', since ? '放开才' : '刚开机', up - since, RC_WAIT));
		if (!enabled()) return logDebug('放开后恢复：管控服务没启用（家长停用或卸载中），回滚不了的暂停到期了也不试运行');
		const w = rcTake(up, now()), v = mainVersion();
		if (!w || !lock()) return;
		log(sprintf('回滚不了的暂停到期了：让 %s 在暂停中再试运行一次，体检通过才恢复管控（今天第 %d 次，含看门狗重启）', v, w.n));
		if (holdSet('retry', HOLD_TRIAL, v)) {
			stepsReset(); mainStart();
			const why = health(v, netState());
			if (!why) { holdClear(); log('再试运行体检通过，恢复管控'); }
			else { failOpen(); holdSet('fail', HOLD_FAIL, v); log('再试运行还是不过（' + why + '），继续放开，再暂停 1 天'); }
		}
		unlock();
		return;
	}
	if (rulesOn()) return;   // 规则在：正常管控中，最常见，不记
	if (up - since < RC_WAIT) return logDebug(sprintf('放开后恢复：%s %d 秒，不到 %d 秒不动', since ? '放开才' : '刚开机', up - since, RC_WAIT));
	if (!enabled()) return logDebug('放开后恢复：管控服务没启用（家长停用或卸载中），不动');
	const t = now(), m = mtime(cfg.run + '/status.json');
	if (m && t - m < RC_WAIT) return logDebug(sprintf('放开后恢复：状态 %d 秒前还在更新，不动', t - m));
	const w = rcTake(up, t);
	if (!w) return;
	log(sprintf('管控停着、规则不在已超过 %d 分钟，重新启动管控（今天第 %d 次，含看门狗重启）', int(RC_WAIT / 60), w.n));
	mainStart();
}
// 2.2.1 及以前：射频本来就起不来的路由器，回滚后也判「WiFi 没起来」，把好好的新版本记成坏版本、再也不升。改了体检后撤掉这种记录
function forgiveWifi() {
	const lu = readJson(F('last.json'), null);
	if (lu?.result != 'fail' || !lu?.to || !match(lu.reason ?? '', /^(上次没装完：)?WiFi 没起来；.*回滚后仍不正常：WiFi 没起来，已放开网络$/)) return;
	if (index(bad(), lu.to) < 0) return;
	unmarkBad(lu.to);
	log('撤掉坏版本记录 ' + lu.to + '：当时判失败是因为射频本来就起不来，和新版本无关');
}

function daemon() {
	inDaemon = true;
	fs.mkdir(cfg.dir, 0700);
	if (lock()) { guard('收尾上次升级', finishPending); if (held) unlock(); }
	guard('撤坏版本记录', forgiveWifi);
	const ck = readJson(F('checkin.json'), null);
	let fails = 0, retryAt = 0, okDay = '';
	// 开机补报：一天没报到过；或者刚开机（开机 15 分钟内）、又不在服务期内——服务期外不连门铃，
	// 家长不在家续了费，断电重开路由器也能让它 5–30 分钟内取到新凭证
	const up = fs.readfile(getenv('DOTI_UPTIME') || '/proc/uptime'), boot = up != null && +split(up, ' ')[0] < 900;
	const svc = readJson(cfg.etc + '/remote.json', null)?.on === true && (readJson(cfg.etc + '/member.json', null)?.x ?? 0) > now();
	let catchUp = !ck?.at || now() - ck.at > 86400 || (boot && !svc) ? now() + 300 + int(rnd() * 1500) : 0;
	if (getenv('DOTI_UPD_ONCE')) catchUp = catchUp ? now() : 0;
	// 开机补装：路由器晚上关机，凌晨 2–6 点一直不在线，就永远等不到安装时间。刚开机的，开机 5–30 分钟后（按开机时长算，
	// 那时时钟多半已对过）看开机前有没有错过最近一次凌晨窗口：错过了就记开机补装标记，今天还没报到的马上报到，有新版本就装
	const up0 = boot ? +split(up, ' ')[0] : 0, bootPrev = ck?.at ?? 0;
	let bootAt = boot ? up0 + (getenv('DOTI_UPD_ONCE') ? 0 : 300 + int(rnd() * 1500)) : 0;
	let told = '';   // 已经安排过补报的升级结果
	while (true) {
		const t = now(), id = identity(), lt = localtime(t), sec = lt.hour * 3600 + lt.min * 60 + lt.sec;
		const c = readJson(F('checkin.json'), null);
		// 装完（主程序升级、回滚、升级程序换副本）有没报的结果：隔开云端 60 秒的限制主动补报一次，开发管理里马上能看到新版本，
		// 不等第二天的每日报到。已经排着更晚的报到（开机后随机错开的补报到、报到失败后的重试）就提前到这个时间：
		// 升级时停管控会重启 DNS，那一刻的报到常失败，排的重试要几分钟以上，回滚结果不能跟着等。每个结果只安排一次，补报没成功就照常重试
		const lu = readJson(F('last.json'), null), su = readJson(F('selfup.json'), null);
		const un = (lu && !lu.sent ? 'm' + lu.at : '') + (su && !su.sent ? 'u' + su.at : '');
		if (un && un != told) {
			told = un;
			const at = max(t, (c?.at ?? 0) + 65);
			if (retryAt) retryAt = min(retryAt, at); else catchUp = catchUp ? min(catchUp, at) : at;
		}
		if (bootAt && uptime() >= bootAt) {
			bootAt = 0;
			if (missedWindow(bootPrev, t)) {
				fs.mkdir(cfg.run, 0700);
				if (writeSafe(lateF(), '' + t)) {
					log('开机前错过了凌晨的升级时间：有新版本就马上装');
					if (c?.day != today(t) && !retryAt) catchUp = catchUp ? min(catchUp, t) : t;
				}
			}
		}
		const want = nowWanted(), flag = want ? nowFlag() : '';
		const age = guard('装好时间', () => installAge(id.id ?? ''));
		const daily = c?.day != today(t) && okDay != today(t) && sec >= slot(id.id ?? '') && sec < 6 * 3600;
		const due = id.registered && ((catchUp && t >= catchUp && !retryAt) || (retryAt && t >= retryAt) || (want && !retryAt) || (!retryAt && (daily || rampDue(age))));
		if (due) {
			const r = guard('报到', () => checkinAndAct(want));
			if (r) {
				fails = 0; retryAt = 0; catchUp = 0; okDay = today(t);
				ramp.last = age; ramp.jit = 0.9 + rnd() * 0.2;
				// 马上检查升级时升级程序和主程序都有新版：先换升级程序副本、退出由 procd 拉起，这次「马上」先不记成处理过，
				// 新副本起来后照「马上」再报到一次（撞 60 秒限制就 65 秒后再报），再装主程序。同一次「马上」只换一次副本：
				// 新副本起不来、被换回旧副本时，旧副本不再换，直接装主程序（不然会反复下载、反复重启）
				const tried = want && readJson(F('updnow-self.json'), null)?.v == flag;
				const self = r.updater && !tried ? guard('升级程序自更新', () => selfUpdate(r.updater)) : false;
				if (self) {
					if (want) { writeJson(F('updnow-self.json'), { v: flag, at: t }); log('马上检查升级：先换升级程序新副本，重启后接着装主程序'); }
					return 0;
				}
				if (want) { writeJson(F('updnow.json'), { v: flag, at: t }); log('马上检查升级：已报到' + (r.target || r.updater ? '，有新版本' : '，没有新版本')); }
				// 有升级程序新副本时这次报到没装主程序（先换副本）；新副本没换成（换过、起不来）就在这里接着装
				if (want && r.updater && fs.stat(F('pending.json')) && lock()) { guard('安装', () => tryPending(true)); if (held) unlock(); }
			}
			// 报得太勤（刚报过不到 60 秒，比如马上检查升级时刚换了升级程序）：65 秒后再报，不算失败、不退避
			else if (lastErr == 'LIMIT') retryAt = t + 65;
			else {
				log('报到没成功：' + (lastErr ?? '连不上云端或回包不对') + (fails < length(RETRY) ? '，稍后再试' : '，今天先不试了，等下一次'));
				if (++fails <= length(RETRY)) retryAt = t + int(RETRY[fails - 1] * (0.7 + rnd() * 0.6));
				else {   // 这一轮放弃：按节奏等下一次，不连着重试；马上检查升级的请求也就此结束（记成处理过），不然会立刻再来一轮
					fails = 0; retryAt = 0; catchUp = 0; ramp.last = age;
					if (want) { writeJson(F('updnow.json'), { v: flag, at: t, gaveUp: true }); log('马上检查升级：报到一直没成功，这次请求先放弃'); }
				}
			}
		}
		// 待装的只在今天报到过之后装：报到时云端不再给（叫停了）会清掉待装，白天领的任务不会在凌晨抢在当天报到前装上。
		// 单独报到交接来的升级程序新副本（updoffer.json，对应的待装版本要对得上）：先换副本、退出由 procd 拉起，主程序由新副本装。
		// 交接只用一次（读到就删）：换不成（不比自己新、上次换上没起来、下载或自检不过）照常装，不每圈重试，不让升级程序的问题挡住主程序
		else if (fs.stat(F('pending.json')) && c?.day == today(t) && lock()) {
			const uo = readJson(F('updoffer.json'), null), pd = uo ? signed(readKey(F('pending.json'))) : null;
			if (uo) fs.unlink(F('updoffer.json'));
			if (pd && type(uo) == 'object' && uo.ver == pd.version && guard('升级程序自更新', () => selfUpdate(uo.u))) { if (held) unlock(); log('有升级程序新副本：先换副本，重启后由新副本装主程序'); return 0; }
			guard('安装', () => tryPending(false)); if (held) unlock();
		}
		// 回滚在等旧版本安装包：到点再试
		if ((readJson(F('state.json'), null)?.rbNext ?? 0) && lock()) { guard('回滚重试', finishPending); if (held) unlock(); }
		if (!fs.stat(LOCK())) { if (!guard('看门狗', watchdog)) guard('放开后恢复', recover); }   // 升级、回滚时不看（那时本来就停着）
		if (getenv('DOTI_UPD_ONCE')) break;
		// 每分钟一圈；中间每 5 秒看一眼要不要马上检查升级，有就提前进下一圈
		// 等报到重试（retryAt）时不提前醒，不然有马上检查升级的请求时会空转
		for (let i = 0; i < 12 && !(nowWanted() && !retryAt); i++) sleep(5000);
	}
	return 0;
}

// 自检
function selftest() {
	if (hmacSha256('key', 'The quick brown fox jumps over the lazy dog') != 'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8') return 1;
	let h = '';
	for (let b in ED.sha512('abc')) h += sprintf('%02x', b);
	if (h != 'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f') return 1;
	if (!fs.stat(pubkey())) return 1;
	return 0;
}

const cmd = ARGV[0];
if (cmd == 'daemon') exit(daemon());
else if (cmd == 'checkin') exit(checkinAndAct() ? 0 : 1);
else if (cmd == 'install') { if (lock()) { tryPending(true); unlock(); } exit(0); }
else if (cmd == 'selftest') exit(selftest());
else if (cmd == 'version') { print(VERSION + '\n'); exit(0); }
else { warn('用法：doti-update daemon | checkin | install | selftest | version\n'); exit(2); }
