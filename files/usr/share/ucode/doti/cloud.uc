// 云端请求
'use strict';
import * as fs from 'fs';

// 云端地址：主地址和备用地址，主地址网络不通（没有 JSON 回包）时用备用。地址文件随主程序包安装，卸载后就没有了
export function urls() {
	const sys = getenv('DOTI_SYSROOT') || '';
	const a = getenv('DOTI_CLOUD') || trim(fs.readfile(sys + '/usr/share/doti/cloud') ?? '');
	const b = getenv('DOTI_CLOUD_BACKUP') ?? trim(fs.readfile(sys + '/usr/share/doti/cloud-backup') ?? '');
	return filter([a, b], (u, i) => u && (i == 0 || u != a));
};
export function url() { return urls()[0] ?? ''; };

export function envelope(hmac, id, op, ts, body) {
	const b = sprintf('%J', body ?? {});
	if (op == 'register') return { op, body: b };
	return { op, id: id.id, ts, body: b, sig: hmac(id.key, 'doti1|req|' + op + '|' + ts + '|' + b) };
};

// 请求临时文件：带进程号和随机数。几个进程可能同时发同一种请求（一键修复的「完成」还在发，重新安装已经开始），
// 同名文件会被对方覆盖、发完删掉，两边各丢一条
export function reqFile(dir, op) {
	const f = fs.open('/dev/urandom', 'r'), b = f ? f.read(4) : null;
	if (f) f.close();
	let r = '';
	for (let i = 0; i < length(b ?? ''); i++) r += sprintf('%02x', ord(b, i));
	return dir + '/req-' + op + '-' + (fs.readlink('/proc/self') ?? '0') + '-' + r + '.json';
};

// us：事先取好的地址（地址文件会被删掉的场合用，比如卸载之后），不传就现读
export function post(hmac, id, op, ts, body, dir, timeout, us) {
	if (type(us) != 'array') us = urls();
	timeout = type(timeout) == 'int' && timeout > 0 ? timeout : 10;
	if (!length(us)) return null;
	const f = reqFile(dir, op);
	fs.writefile(f, sprintf('%J', envelope(hmac, id, op, ts, body)));
	fs.chmod(f, 0600);
	let r = null;
	for (let u in us) {
		const p = fs.popen(sprintf("%s -q -T %d -O - --post-file='%s' '%s' 2>/dev/null", getenv('DOTI_FETCH') || 'uclient-fetch', timeout, f, u), 'r');
		const out = p ? p.read('all') : null;
		if (p) p.close();
		try { r = json(out ?? ''); } catch (e) { r = null; }
		if (type(r) == 'object') break;
		r = null;
	}
	fs.unlink(f);
	return r;
};

// 失败重试的退避时间
export function backoff(fails, base, cap) {
	let g = base;
	for (let i = 1; i < fails && g < cap; i++) g *= 2;
	const f = fs.open('/dev/urandom', 'r'), b = f.read(1);
	f.close();
	return int(min(g, cap) * (0.5 + ord(b, 0) / 255.0));
};
