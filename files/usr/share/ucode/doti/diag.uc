// 运行日志自动上传：装完 / 升级后第一次自检（install）、自检出现新的缺项（hc）、绑定成功 2 分钟后（bind）各传一份一点守护自己的日志，
// 给开发排查安装和使用问题。装好 30 天内、升级后 7 天内才传；每天最多 5 次（当天装、绑定、再升级或重新安装，各份都能传上）；云端回 stop 就这个版本不再传。
// 不重复传（装完、绑定两份常常只隔几十秒，内容几乎一样）：记下上一份传成功的最后一行（diagup.json 的 last），
// 下一份只传它后面的新行、标 inc；找不到这一行（重启过、日志被系统滚掉、隔得太久超过 200 行）就照旧传最近 200 行。
// 另有：取日志（只要一点守护自己的标签）、清理（MAC、密码）、异常的调用链。都是纯函数，状态由调用方读写（/etc/doti/diagup.json）
'use strict';

export const LINES = 200, LINE_MAX = 240, BODY_MAX = 16384, PER_DAY = 5, TRIES = 3, RETRY = 600, RETRY1 = 60, BIND_WAIT = 120;
export const WIN_NEW = 30 * 86400, WIN_UPG = 7 * 86400;
export const TRIGS = ['install', 'bind', 'hc'];

// 一点守护自己写的行：标签 doti、doti-cgi、doti-update 等（logger -t），以及 procd 转进来的标准错误 doti[进程号]（没接住的异常带完整调用链）。
// 系统别的程序（dnsmasq、hostapd、内核、netifd）讲孩子网络 br-doti1 的行不要：可能带孩子设备的主机名
export function own(l) { return !!match(l ?? '', / doti(-[a-z]+)?(\[[0-9]+\])?: /); };

// 清理：MAC 全遮，key / password / psk / token 之类的值去掉；IP、WiFi 名保留（基本都是一点守护按规则生成的，分析要用）。
// 升级程序是单文件，抄了一份（scrub），两边要一样
export function scrubLog(s) {
	s = '' + (s ?? '');
	s = replace(s, /[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}/g, 'xx:xx:xx:xx:xx:xx');
	s = replace(s, /(key|password|passwd|psk|pw|secret|token|sig)(["']?[ \t]*[=:][ \t]*)("[^"]*"|'[^']*'|[^ \t,;}]+)/gi, (m, k, sep) => k + sep + '***');
	return s;
};

// 按字节截断但不切坏 UTF-8
function cut(s, n) {
	if (length(s) <= n) return s;
	let i = n;
	while (i > 0 && (ord(s, i) & 0xC0) == 0x80) i--;
	return substr(s, 0, i) + '…';
}

// 系统日志全文 → 最近 200 行一点守护自己的、清理过、每行最多 240 字节
export function pick(text) {
	const all = filter(split(text ?? '', '\n'), own), out = [];
	for (let i = length(all) > LINES ? length(all) - LINES : 0; i < length(all); i++) push(out, cut(scrubLog(all[i]), LINE_MAX));
	return out;
};

// 只要上一份之后的新行：lines 是 pick 的结果（已清理、截断，和上次存的 last 同一口径），从后往前找 last，
// 找到了回 [它后面的行, true]（可能一行都没有），找不到回 [lines, false]
export function newer(lines, last) {
	if (type(last) != 'string' || last == '') return [lines, false];
	for (let i = length(lines) - 1; i >= 0; i--) {
		if (lines[i] != last) continue;
		const out = [];   // 22.03 的 ucode 没有 slice
		for (let j = i + 1; j < length(lines); j++) push(out, lines[j]);
		return [out, true];
	}
	return [lines, false];
};

// 整包不超过 16KB：超了从最早的行开始丢
export function fit(body) {
	while (length(sprintf('%J', body)) > BODY_MAX && length(body.lines)) shift(body.lines);
	return body;
};

// 异常的调用链（ucode 的异常对象带 stacktrace）：「函数@文件:行 ← …」，最多 6 层，只留文件名；拿不到回空串
export function chain(e) {
	const st = type(e) == 'object' ? e.stacktrace : null;
	if (type(st) != 'array' || !length(st)) return '';
	const fr = [];
	for (let i = 0; i < length(st) && i < 6; i++) {
		const f = st[i];
		push(fr, (f?.function ?? 'main') + '@' + replace('' + (f?.filename ?? '?'), /^.*\//, '') + ':' + (f?.line ?? '?'));
	}
	return join(' ← ', fr);
};

function dayOf(t) { const lt = localtime(t); return sprintf('%04d-%02d-%02d', lt.year, lt.mon, lt.mday); }
function badKey(bad) { return join(',', sort([...(bad ?? [])])); }

// 现在要不要传、传哪一种。st：diagup.json（没有就 null）；o = { ver, t 现在时间, m 开机秒数, hc 最近一次自检（还没做是 null）,
// bound 有没有家长, boundAt 这次进程里第一次看到有家长的开机秒数, tries 这次进程里各种的失败 { trig: { n, next } } }。
// 回 [新的 st, 要传的种类或 null]。st 变了调用方存回去（只在种类状态、计数变化时变）
export function due(st, o) {
	const fresh = type(st) != 'object';
	st = fresh ? {} : { ...st };
	// 新建状态时已经有家长（老版本升上来、保留配置重装）：不算这次绑定
	if (fresh) st.bound = !!o.bound;
	if (!o.bound) st.bound = false;
	if (st.stop && st.stop != o.ver) delete st.stop;
	if (st.stop) return [st, null];
	// 时间窗：第一次传成功前不限；装好（第一次传成功）30 天内；升级后（这个版本第一次传成功）7 天内；这个版本还没传过装完的也算（升级刚开始）
	const open = !st.since || o.t - st.since < WIN_NEW || st.inst != o.ver || (st.verAt && o.t - st.verAt < WIN_UPG);
	if (!open) return [st, null];
	const day = dayOf(o.t);
	if (st.day != day) { st.day = day; st.n = 0; }
	if ((st.n ?? 0) >= PER_DAY) return [st, null];
	const bad = o.hc?.bad ?? [];
	if (o.hc && !length(bad)) st.badKey = '';
	const want = {
		install: !!o.hc && st.inst != o.ver,
		bind: !!o.bound && !st.bound && o.boundAt != null && o.m - o.boundAt >= BIND_WAIT,
		hc: !!o.hc && length(bad) > 0 && badKey(bad) != (st.badKey ?? ''),
	};
	for (let k in TRIGS) if (want[k] && o.m >= (o.tries?.[k]?.next ?? 0)) return [st, k];
	return [st, null];
};

// 记下这次的结果。ok：云端收下了（r 是回包，带云端时间 now、可能带 stop）；不 ok 时 tries 加一（1 分钟、10 分钟后再试），3 次后这一次就算了（当成传过，不再试）。
// last：这份里最后一行（传成功才记，下一份从它后面接着传；这份一行都没有就不动）
export function done(st, o, trig, ok, r, last) {
	st = { ...(st ?? {}) };
	const tr = o.tries[trig] ?? { n: 0, next: 0 };
	if (!ok) {
		tr.n++; tr.next = o.m + (tr.n == 1 ? RETRY1 : RETRY); o.tries[trig] = tr;   // 第一次多半是刚重启过 DNS、网络：1 分钟后再试，之后 10 分钟
		if (tr.n < TRIES) return st;
	}
	delete o.tries[trig];
	const t = type(r?.now) == 'int' ? r.now : o.t;
	if (ok) { st.n = (st.n ?? 0) + 1; if (!st.since) st.since = t; if (type(last) == 'string' && last != '') st.last = last; }
	if (trig == 'install') { st.inst = o.ver; st.badKey = badKey(o.hc?.bad); if (ok) st.verAt = t; }   // 装完那份已带上当时的缺项
	if (trig == 'bind') st.bound = true;
	if (trig == 'hc') st.badKey = badKey(o.hc?.bad);
	if (ok && r?.stop) st.stop = o.ver;
	return st;
};
