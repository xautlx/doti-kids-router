// 运行错误：按类型每天计数、最近一次的说明，某类错误在这个版本上第一次出现时附出错前的几行日志（现场）。
// 只记在内存盘，随主程序的数据包（report.json）报到时带上；上报前统一清理（MAC、IP、WiFi 名、密码之类）
'use strict';

export const TYPES = ['crash', 'stall', 'loop', 'nft', 'dns', 'cloud', 'store', 'bell', 'wifi', 'usage'];
export const MAX_TYPES = 10, MSG_MAX = 120, CTX_LINES = 8, CTX_PER_DAY = 3, DEDUP = 60, SYS_LINES = 6;
// 崩溃、卡住每次的原因可能不同：每次都附现场，当天只留最近 CTX_ROLL 段（新的顶掉旧的，云端按时间累积）；
// 其余类型在这个版本上第一次出现时附一次就够
export const CTX_ROLL = 3, ROLL_TYPES = ['crash', 'stall'];

// 按字节截断但不切坏 UTF-8（续字节 10xxxxxx 不能当开头）
export function cut(s, n) {
	s = '' + (s ?? '');
	if (length(s) <= n) return s;
	let i = n;
	while (i > 0 && (ord(s, i) & 0xC0) == 0x80) i--;
	return substr(s, 0, i) + '…';
};

// 清理：MAC 全遮；IPv4 只留前两段；DOTI- 开头的 WiFi 名只留编号部分；「」和引号里的名字（WiFi 名、设备名、称呼）换成占位；
// key= / password / passwd / pw 后面的值去掉
export function scrub(s) {
	s = '' + (s ?? '');
	s = replace(s, /[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}/g, 'xx:xx:xx:xx:xx:xx');
	s = replace(s, /([0-9]{1,3})\.([0-9]{1,3})\.[0-9]{1,3}\.[0-9]{1,3}/g, (m, a, b) => a + '.' + b + '.x.x');
	s = replace(s, /(key|password|passwd|pw|secret|token)(["']?[ \t]*[=:][ \t]*)("[^"]*"|'[^']*'|[^ \t,;}]+)/gi, (m, k, sep) => k + sep + '***');
	s = replace(s, /「[^」]*」/g, (m) => match(m, /^「DOTI-[0-9A-F]{4}(-[0-9A-Z]+)?」$/) ? m : '「…」');
	s = replace(s, /"([^"]{1,64})"/g, (m, x) => match(x, /^DOTI-[0-9A-F]{4}(-[0-9A-Z]+)?$/) || match(x, /^[a-z_.]{1,32}$/) ? m : '"…"');
	return s;
};

// 一段现场：出错前最近 CTX_LINES 行日志（清理过），extra() 给的出错那一刻的状态和系统告警
function mkCtx(typ, t, ver, lines, extra) {
	const ls = [];
	for (let i = length(lines) > CTX_LINES ? length(lines) - CTX_LINES : 0; i < length(lines); i++) push(ls, cut(scrub(lines[i]), 160));
	const c = { type: typ, at: t, ver, lines: ls };
	let x = null;
	try { x = type(extra) == 'function' ? extra() : extra; } catch (e) { x = null; }
	if (type(x?.sys) == 'string' && x.sys != '') c.sys = cut(x.sys, 160);
	if (type(x?.klines) == 'array' && length(x.klines)) {
		const kl = [], n = length(x.klines);
		for (let i = n > SYS_LINES ? n - SYS_LINES : 0; i < n; i++) push(kl, cut(scrub(x.klines[i]), 160));
		c.klines = kl;
	}
	return c;
}

function dayOf(t) { const lt = localtime(t); return sprintf('%04d-%02d-%02d', lt.year, lt.mon, lt.mday); }
function clean(st) { return type(st) == 'object' ? st : { errs: {}, seen: {}, ctx: [] }; }

// 记一次错误：st 是 errors.json 的内容（没有就 null），返回 [新的 st, 记了没有]。
// 同一类型、同样的说明 60 秒内只算一次（持续的毛病不刷计数）；一天最多 10 种类型，多的归 other；
// 这一类在这个版本上第一次出现、当天现场还没满 3 段时，附 lines（出错前最近几行日志）；崩溃、卡住每次都附，当天只留最近 3 段
// extra 是函数（只在真要附现场时才调，省得每次出错都去读系统状态），返回 { sys: 出错那一刻的状态一行, klines: 系统日志里内核、无线等告警几行 }
export function note(st, typ, msg, t, ver, lines, extra) {
	st = clean(st);
	typ = index(TYPES, typ) >= 0 ? typ : 'other';
	msg = cut(scrub(msg), MSG_MAX);
	const day = dayOf(t), yday = dayOf(t - 86400);
	const errs = {};
	for (let d in keys(st.errs ?? {})) if (d == day || d == yday) errs[d] = st.errs[d];
	const today = errs[day] ?? {};
	if (!today[typ] && length(keys(today)) >= MAX_TYPES) typ = 'other';
	const e = today[typ];
	if (e && e.msg == msg && t - (e.last ?? 0) < DEDUP) return [st, false];
	today[typ] = { n: (e?.n ?? 0) + 1, first: e?.first ?? t, last: t, msg };
	errs[day] = today;
	const seen = type(st.seen) == 'object' ? st.seen : {};
	const sv = type(seen[ver]) == 'array' ? seen[ver] : [];
	let ctx = filter(type(st.ctx) == 'array' ? st.ctx : [], c => dayOf(c.at ?? 0) == day || dayOf(c.at ?? 0) == yday);
	const roll = index(ROLL_TYPES, typ) >= 0;
	if (roll && type(lines) == 'array' && length(lines)) {
		push(ctx, mkCtx(typ, t, ver, lines, extra));
		// 当天同一类只留最近 CTX_ROLL 段：从最早的删起，别的类型、昨天的不动
		let n = length(filter(ctx, c => c.type == typ && dayOf(c.at) == day));
		ctx = filter(ctx, c => { if (n > CTX_ROLL && c.type == typ && dayOf(c.at) == day) { n--; return false; } return true; });
	}
	else if (!roll && length(filter(sv, x => x == typ)) < 1) {
		// 当天现场满了就算见过（不再试）；还没有日志可附（刚启动）先不算，下次出现再附
		const nToday = length(filter(ctx, c => dayOf(c.at) == day && index(ROLL_TYPES, c.type) < 0));   // 崩溃、卡住的滚动现场不占这 3 段
		if (nToday >= CTX_PER_DAY) push(sv, typ);
		else if (type(lines) == 'array' && length(lines)) {
			push(ctx, mkCtx(typ, t, ver, lines, extra));
			push(sv, typ);
		}
	}
	const sn = {};
	sn[ver] = sv;   // 只记当前版本见过哪些：换了版本，同样的错误再附一次现场
	return [{ errs, seen: sn, ctx }, true];
};

// 报到用的部分：今天、昨天的计数和现场（不带 seen）。按 t 的日期过滤：没有新错误写入时文件不会自己清，
// 前天及更早的不再带上；崩溃、卡住的滚动现场只带今天的（昨天的白天已经随报到上去了，免得包太大把现场整个丢掉）
export function forReport(st, t) {
	st = clean(st);
	const day = dayOf(t), yday = dayOf(t - 86400), errs = {};
	for (let d in keys(type(st.errs) == 'object' ? st.errs : {})) if (d == day || d == yday) errs[d] = st.errs[d];
	const ctx = filter(type(st.ctx) == 'array' ? st.ctx : [], c => dayOf(c?.at ?? 0) == day || (dayOf(c?.at ?? 0) == yday && index(ROLL_TYPES, c?.type) < 0));
	return { errs, ctx };
};
