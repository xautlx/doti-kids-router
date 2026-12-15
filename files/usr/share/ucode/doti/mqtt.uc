// 门铃用的极简 MQTT 3.1.1 客户端：只做连接（不带用户名密码、清掉旧会话）、订阅一个主题（QoS 0）、心跳三件事，
// 收到消息只当作「门铃响了一下」，内容不看。这里只拼报文、解析回包，收发由 bell-nc（系统自带的 nc）负责。
// 不 import 别的模块（老版 ucode 模块里不能再 import）。
'use strict';

function u16(n) { return chr((n >> 8) & 255, n & 255); }
function str(s) { return u16(length(s)) + s; }

// 剩余长度：每字节 7 位，最高位表示后面还有
function remLen(n) {
	let o = '';
	for (let i = 0; i < 4; i++) {
		let b = n % 128;
		n = int(n / 128);
		if (n > 0) b += 128;
		o += chr(b);
		if (n == 0) break;
	}
	return o;
}
function pkt(head, v) { return chr(head) + remLen(length(v)) + v; }

export const CONNACK = 2, PUBLISH = 3, SUBACK = 9, PINGRESP = 13;
export const PING = chr(0xc0, 0);

// 连接：协议名 MQTT、级别 4（3.1.1）、标志 0x02（清掉旧会话）、心跳秒数、客户端 ID
export function connect(id, keep) {
	return pkt(0x10, str('MQTT') + chr(4, 2) + u16(keep) + str(id));
};

// 订阅一个主题，QoS 0
export function subscribe(pid, topic) {
	return pkt(0x82, u16(pid) + str(topic) + chr(0));
};

// 写成 printf 能认的八进制转义（\NNN），交给 shell 原样发出去；只含反斜杠和数字，放进单引号里不用再转义
export function esc(b) {
	let o = '';
	for (let i = 0; i < length(b); i++) o += sprintf('\\%03o', ord(b, i));
	return o;
};

// 读一个报文。rd(n) 读 n 个字节（读到结尾返回空串或 null）。返回 { type, flags, body }，读不全（连接断了）返回 null。
// 老版 ucode（OpenWrt 22.03 自带）单独读 1 个字节、恰好是 0 时会得到空串，和读到结尾分不清；多读几个字节时 0 能正常带回来。
// 所以先一次读 2 个字节（报文头 + 剩余长度的第一个字节，每个报文至少这么长）；剩余长度后面的字节不会是 0；
// 报文体只有 1 个字节时读到空串当作 0（真是结尾的话下一个报文就读不到了）
export function read(rd) {
	const h = rd(2);
	if (h == null || length(h) < 2) return null;
	const t = ord(h, 0);
	let n = 0, mul = 1, b = ord(h, 1);
	for (let i = 0; ; i++) {
		n += (b & 127) * mul;
		if (b < 128) break;
		if (i >= 3) return null;
		mul *= 128;
		const c = rd(1);
		if (c == null || length(c) < 1) return null;
		b = ord(c, 0);
	}
	let body = '';
	if (n == 1) {
		const c = rd(1);
		if (c == null) return null;
		body = length(c) ? c : chr(0);
	}
	else if (n > 1) {
		body = rd(n);
		if (body == null || length(body) < n) return null;
	}
	return { type: t >> 4, flags: t & 15, body };
};

// 连接被拒的原因码（0 = 接受）；不是 CONNACK 或格式不对返回 -1
export function connRc(p) {
	return p?.type == CONNACK && length(p.body) >= 2 ? ord(p.body, 1) : -1;
};

// 订阅被拒（服务器回 0x80）
export function subFailed(p) {
	return p?.type == SUBACK && length(p.body) >= 3 && ord(p.body, length(p.body) - 1) >= 0x80;
};
