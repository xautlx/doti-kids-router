// 运行自检（报到带 hc，云端存在设备上，新装的有缺项时告警）：关键组件和功能在不在、起没起来。
// 只有组件名和状态，不含家里设备的任何信息。依赖由调用方传入，方便测试：
//   o = { stat(path) → 真假, sh(cmd) → 输出, ubus, nft, wdrv 无线驱动（逗号分隔）,
//         adminWant 家长 WiFi 配了几个（开着的）, adminUp 实际起来几个, kidsWant 开着的孩子网络数, kidsUp 实际起来的孩子网络数,
//         updVer 在用的升级程序版本（空串 = 没装上） }
// 回 { bad: [缺项], opt: [可选组件没装上的] }，都按名字排序
'use strict';

// 开源无线驱动（mac80211 = mt76、ath 等）才能被一点守护管：别的（联发科闭源 mtwifi 等）WiFi 功能用不了
export function wdrvBad(wdrv) {
	for (let t in split(wdrv ?? '', ',')) if (t != '' && t != 'mac80211') return true;
	return false;
};

// uhttpd 里一点守护的两个实例（小程序用 8899、后台用 8900）在不在跑：ubus call service list 的输出。
// procd 里实例按 instance1、instance2… 编号，不是配置段名，所以按启动参数里的监听端口认
export function webOk(text, ports) {
	let s = null;
	try { s = json(text || 'null'); } catch (e) { return false; }
	const ins = s?.uhttpd?.instances;
	if (type(ins) != 'object') return false;
	for (let p in ports ?? [ 8899, 8900 ]) {
		let ok = false;
		for (let k in keys(ins)) {
			const x = ins[k];
			if (x?.running === true && type(x?.command) == 'array' && index(join(' ', x.command), ':' + p) >= 0) ok = true;
		}
		if (!ok) return false;
	}
	return true;
};

// 升级程序比 2.2.0 老（没有内置验签）；没装上（空串）、认不出的不算
export function updOld(v) {
	const m = match(v ?? '', /^([0-9]+)\.([0-9]+)/);
	return !!m && (+m[1] < 2 || (+m[1] == 2 && +m[2] < 2));
};

export function check(o) {
	const bad = [], opt = [];
	// 门铃（远程命令即时送达）：默认用门铃组件 mosquitto_sub；它装不上、系统有 nc 时主程序用自带客户端兜底，也不算缺
	if (!o.stat('/usr/bin/nc') && !o.stat('/bin/nc') && !o.stat('/usr/bin/mosquitto_sub')) push(bad, 'mqtt');
	// 验签组件：升级程序 2.2.0 起自带验签，没有 usign 只是慢，算可选；更老的升级程序没有它就升级不了，算缺项
	if (!o.stat('/usr/bin/usign')) push(updOld(o.updVer) ? bad : opt, 'usign');
	if (!webOk(o.sh(o.ubus + " -t 3 call service list '{\"name\":\"uhttpd\"}' 2>/dev/null"))) push(bad, 'web');
	if (trim(o.sh(o.nft + ' list table inet doti >/dev/null 2>&1; echo $?')) != '0') push(bad, 'nft');
	if (wdrvBad(o.wdrv)) push(bad, 'wdrv');
	if ((o.adminWant ?? 0) > 0 && (o.adminUp ?? 0) == 0) push(bad, 'admin');   // 家长 WiFi 配了但一个都没起来
	if ((o.kidsUp ?? 0) < (o.kidsWant ?? 0)) push(bad, 'kids');               // 开着的孩子网络没全起来
	if (!o.stat('/usr/lib/ucode/socket.so') && !(o.stat('/usr/lib/lua/nixio.so') && o.stat('/usr/bin/lua'))) push(opt, 'udp');   // 电脑版微信用的 UDP 通道组件
	const r = { bad: sort(bad), opt: sort(opt) };
	if (o.bellMode == 'sub' || o.bellMode == 'nc') r.bell = o.bellMode;   // 门铃这次走的哪条路：门铃组件 sub / 自带 nc 兜底（看兜底用了多少台）
	return r;
};

// ---------- 补装：自检发现缺的组件，后台自动补装（dep-fix） ----------
// 能补的只有装包能解决的四项：门铃组件、网页服务、在线升级验签组件、电脑版微信通道组件。
// need：连着看到几次才补（网页服务可能正好在重启，看到两次再动手）；max：同一版本最多补几次（四项一样，约 4 天），到了就不再自动补，等下一个版本。
// 换版本（新装、升级）次数清零：新版本装好后的第一次自检（启动 3 分钟）就补，之后按 GAPS 拉长间隔，
// 头一天密集（10 分钟、30 分钟、1、2、4 小时），之后每 6 小时一次
export const FIX = {
	mqtt: { need: 1, max: 20, name: '门铃组件' },
	web: { need: 2, max: 20, name: '网页服务' },
	usign: { need: 1, max: 20, name: '在线升级验签组件' },
	udp: { need: 1, max: 20, name: '电脑版微信通道组件', opt: true },
};
export const GAPS = [ 600, 1800, 3600, 7200, 14400, 21600 ];

// 后台正在补装的项（dep-fix 写在锁文件旁边，items 为空格分开的名字）：从缺项、可选里挪到 fix（「后台补装中」），
// 不算缺、不告警；补不上的下一轮自检照常算缺
export function fixing(h, items) {
	if (type(h) != 'object') return h;
	const f = filter(split(trim(items ?? ''), /[ \t\n]+/), x => FIX[x] != null);
	if (!length(f)) return h;
	const ing = x => index(f, x) >= 0;
	return { ...h, bad: filter(h.bad ?? [], x => !ing(x)), opt: filter(h.opt ?? [], x => !ing(x)),
		fix: sort(filter(f, x => index(h.bad ?? [], x) >= 0 || index(h.opt ?? [], x) >= 0)) };
};

// 补过 n 次后，离上次至少隔多久再补
function gapOf(n) { return n <= 0 ? 0 : GAPS[min(n, length(GAPS)) - 1]; }

function fixState(st, ver) {
	return (type(st) == 'object' && st.v == ver && type(st.it) == 'object') ? st : { v: ver, it: {} };
}

// 这一轮要补哪几项。st：存着的补装记录 { v 版本, it: { 名字: { n 补过几次, at 上次补的时间 } } }；
// h：自检结果；seen：连着看到的次数（只在内存里）；t：现在的时间。
// 回 { st 新记录, changed 要不要存, run [这次要补的], seen }；调用方真的启动了补装再 mark
export function fixPlan(st, h, ver, t, seen) {
	const s0 = st;
	st = fixState(st, ver);
	let changed = st !== s0;
	const want = filter([ ...(h?.bad ?? []), ...(h?.opt ?? []) ], x => FIX[x] != null);
	const seen2 = {}, run = [];
	for (let k in keys(st.it)) if (index(want, k) < 0) { delete st.it[k]; changed = true; }   // 好了：清掉记录，下次再缺从头来
	for (let k in want) {
		seen2[k] = (seen?.[k] ?? 0) + 1;
		if (seen2[k] < FIX[k].need) continue;
		const e = st.it[k] ?? { n: 0, at: 0 };
		if (e.n >= FIX[k].max) continue;
		if (e.at > t) { e.at = t; st.it[k] = e; changed = true; }   // 时钟往回调过：从现在重新算间隔
		if (t - e.at >= gapOf(e.n)) push(run, k);
	}
	return { st, changed, run: sort(run), seen: seen2 };
};

// 记下这一轮启动了补装
export function fixMark(st, ver, run, t) {
	st = fixState(st, ver);
	for (let k in run) { const e = st.it[k] ?? { n: 0, at: 0 }; st.it[k] = { n: e.n + 1, at: t }; }
	return st;
};

// 补装脚本的结果 r = { at, net: 0/1, r: { 名字: { ok, er } } } → { st, notes: [{ err 真假, msg }] }。opt：这一轮自检的可选项
// （h.opt；电脑版微信通道组件总是可选）。
// 网络不通（国内镜像、官方源都连不上）没真装：这次不算次数，过 10 分钟再试；装不上记运行错误（随报到上云），
// 可选组件装不上只记日志（缺了也只是那一样用不了，自检照样列在可选里，不算出错）；
// 内存不够（mem，可用内存 KB）没装：算一次、按间隔往后推，不算错误（小内存机器上常态，靠门铃 nc 兜底等照常用）
export function fixDone(st, ver, r, opt) {
	st = fixState(st, ver);
	const notes = [];
	if (type(r?.r) != 'object') return { st, notes };
	for (let k in sort(keys(r.r))) {
		const f = FIX[k], x = r.r[k], e = st.it[k];
		if (!f) continue;
		if (x?.ok === true && x?.mem != null) push(notes, { err: false, msg: '补装' + f.name + '：路由器内存不够，没装，先用系统自带的 nc 连门铃' });
		else if (x?.ok === true) push(notes, { err: false, msg: '已补装' + f.name });
		else if (x?.mem != null) {
			const n = e?.n ?? 1;
			push(notes, { err: false, msg: sprintf('补装%s：路由器可用内存只有 %dMB，这次没装（%d/%d）%s', f.name, int((x.mem ?? 0) / 1024), n, f.max, n >= f.max ? '，不再自动补' : '，过一阵再试') });
		}
		else if (x?.busy) {
			// 别处正在补装（进行中）：不算这一次
			if (e && e.n > 0) st.it[k] = { n: e.n - 1, at: (r.at ?? e.at) + GAPS[0] - gapOf(e.n - 1) };
			push(notes, { err: false, msg: '补装' + f.name + '：后台正在补装，等它装完' });
		} else if (r.net === 0) {
			if (e && e.n > 0) st.it[k] = { n: e.n - 1, at: (r.at ?? e.at) + GAPS[0] - gapOf(e.n - 1) };
			push(notes, { err: false, msg: '补装' + f.name + '：连不上软件源，过一会儿再试' });
		} else {
			const n = e?.n ?? 1;
			push(notes, { err: !(f.opt || index(opt ?? [], k) >= 0), msg: sprintf('补装%s没成功（%d/%d）%s：%s', f.name, n, f.max, n >= f.max ? '，不再自动补' : '', x?.er || '原因不明') });
		}
	}
	return { st, notes };
};
