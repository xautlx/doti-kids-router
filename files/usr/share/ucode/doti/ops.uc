// 家长操作，局域网接口和远程命令共用
'use strict';

export const ACTIONS = ['open', 'limit', 'openAll', 'limitAll', 'auto'];
export const MAX_MIN = 720, MAX_DELAY = 60;

function intIn(v, lo, hi) { return type(v) == 'int' && v >= lo && v <= hi; }

export function make(d) {
	const S = d.settings, F = d.store, W = d.wifi;
	const etc = F.etc, readJson = F.readJson, withLock = F.withLock, writeJson = F.writeJson;

	function netKeys() { return map(readJson(etc('nets.json'), []), n => n.key); }
	function settingsNow(code) { return readJson(etc('settings.json'), null) ?? S.defaults(netKeys(), code); }

	// at：远程命令的发出时间（云端时间）。开放 / 限速 N 分钟从发出时算，送晚了只给剩下的，过了就 LATE（作废）
	// delay：限速延迟几分钟开始（限速 N 分钟、今天一直限速可带），从发出时算
	function today(b, byIdx, now, at) {
		const act = b?.action, timed = act == 'open' || act == 'limit';
		if (index(netKeys(), b?.key) < 0 || index(ACTIONS, act) < 0) return [null, 'BAD_REQUEST'];
		if (timed && !intIn(b.minutes, 1, MAX_MIN)) return [null, 'BAD_REQUEST'];
		if (b.delay != null && ((act != 'limit' && act != 'limitAll') || !intIn(b.delay, 1, MAX_DELAY))) return [null, 'BAD_REQUEST'];
		const start = b.delay ? (at ?? now) + b.delay * 60 : null;
		const lt0 = localtime(now), mid = now - (lt0.hour * 3600 + lt0.min * 60 + lt0.sec) + 86400;
		if (start != null && start >= mid) return [null, 'LATE'];   // 延迟到半夜 12 点以后：临时安排只管今天，不执行
		const until = timed ? (start ?? at ?? now) + b.minutes * 60 : null;
		if (until != null && until <= now) return [null, 'LATE'];
		const lt = localtime(now), date = sprintf('%04d-%02d-%02d', lt.year, lt.mon, lt.mday);
		const r = withLock(() => {
			const t = readJson(etc('today.json'), null) ?? { seq: 0, plans: {} };
			const old = t.plans[b.key];
			if (at != null && old && old.date == date && (old.at ?? 0) > at) return 'STALE';
			if (act == 'auto') { delete t.plans[b.key]; t.cancel ??= {}; t.cancel[b.key] = { by: byIdx, at: now }; }
			else {
				t.seq++;
				t.plans[b.key] = { seq: t.seq, date, action: act, at: at ?? now, by: byIdx,
					...(timed ? { minutes: b.minutes, until } : {}), ...(start ? { start, delay: b.delay } : {}) };
			}
			return writeJson(etc('today.json'), t) ? true : 'INTERNAL';   // 写不进（闪存满、只读）：不能回成功
		}, now);
		if (r[1]) return [null, 'INTERNAL'];
		return r[0] === true ? [true, null] : [null, r[0]];
	}

	function saveSettings(code, body, now) {
		const r = withLock(() => {
			const m = S.merge(settingsNow(code), body, netKeys(), code);
			if (!m.err && !length(m.conflicts) && !writeJson(etc('settings.json'), m.settings)) return { err: 'INTERNAL' };
			return m;
		}, now);
		return r[1] ? { err: 'INTERNAL' } : r[0];
	}

	// netoff.json 显式保存网络意图（true 关闭、false 开启）；缺键才兼容旧无线配置，写后通知常驻程序重读
	function netOff(key, off) {
		const r = withLock(() => {
			const cur = readJson(etc('netoff.json'), null) ?? {};
			cur[key] = off;
			return writeJson(etc('netoff.json'), cur) ? null : 'INTERNAL';
		}, d.now ? d.now() : time());
		if (r[1]) return 'INTERNAL';
		if (!r[0] && d.bumpGen) d.bumpGen();
		return r[0];
	}

	// 家长意图独立保存；无线只是接入渠道，不以热点运行状态代替网络开关。
	function wifiToggle(key, on) {
		if (index(netKeys(), key) < 0 || type(on) != 'bool') return 'BAD_REQUEST';
		const e = netOff(key, !on);
		if (e) return e;
		const b = W.bins(), ifs = W.ifacesOf(W.load(b), W.kidNet(key));
		const cmds = W.cmdsDisabled(ifs, on);
		if (length(cmds) && !W.apply(b, cmds)) return 'INTERNAL';
		return null;
	}
	// 各 WiFi 现在的密码：孩子网络按 key，家长 WiFi 是 admin（家长手机的恢复备份用，只走局域网）
	function wifiKeys(code) {
		const o = W.load(W.bins()), out = {};
		for (let k in netKeys()) { const f = W.ifacesOf(o, W.kidNet(k))[0]; if (f?.key) out[k] = f.key; }
		const p = filter(W.parentIfaces(o, code), x => x.ours && x.key)[0];
		if (p) out.admin = p.key;
		return out;
	}

	// 各 WiFi 密码最后改动的时间 { k1: t, admin: t }：本机按密码摘要比对（摘要只存路由器上），变了就记下当时时间；
	// 第一次记（没有记录文件）一律记 0（不知道什么时候改的）。上报云端的只有时间，家长手机据此判断自己记的密码是不是旧的
	function pwStamp(code, now) {
		const cur = wifiKeys(code);
		const r = withLock(() => {
			const old = readJson(etc('pwat.json'), null), first = old == null, rec = old ?? {}, out = {};
			let dirty = first;
			for (let k in keys(cur)) {
				const h = substr(d.sha(cur[k]), 0, 16);
				if (rec[k]?.h != h) { rec[k] = { h, at: first ? 0 : now }; dirty = true; }
				out[k] = rec[k].at;
			}
			for (let k in keys(rec)) if (cur[k] == null) { delete rec[k]; dirty = true; }
			if (dirty) writeJson(etc('pwat.json'), rec);
			return out;
		}, now);
		return r[0] ?? {};
	}
	function pwAtOf() {
		const rec = readJson(etc('pwat.json'), null) ?? {}, out = {};
		for (let k in keys(rec)) out[k] = rec[k]?.at ?? 0;
		return out;
	}

	// 设 WiFi 密码（局域网和远程共用）：key 是孩子网络或 'admin'（家长 WiFi，root 密码跟着换）；返回 [WiFi 名, 错误]
	function setPassword(key, pw, code) {
		if (!W.validPassword(pw)) return [null, 'PASSWORD'];
		const b = W.bins(), o = W.load(b);
		if (key == 'admin') {
			const ifs = W.parentTargets(o, code);
			if (!length(ifs)) return [null, 'NO_WIFI'];
			W.apply(b, W.cmdsParent(ifs, pw, code));
			if (d.root) d.root(pw);
			if (d.sha) pwStamp(code, d.now ? d.now() : time());
			return [W.adminSsid(code), null];
		}
		if (index(netKeys(), key) < 0) return [null, 'BAD_REQUEST'];
		const ifs = W.ifacesOf(o, W.kidNet(key));
		if (!length(ifs)) return [null, 'NO_WIFI'];
		W.apply(b, W.cmdsKey(ifs, pw));
		if (d.sha) pwStamp(code, d.now ? d.now() : time());
		return [ifs[0].ssid, null];
	}

	// 改家长名单（加锁；版本变了才写、通知常驻程序重读，d.afterParents 有就再调一下）。fn(L) 改名单，可以回错误码
	function editParents(fn, now) {
		const r = withLock(() => {
			const L = readJson(etc('parents.json'), null) ?? d.parents.empty(), before = L.ver;
			const e = fn(L);
			if (L.ver != before && !writeJson(etc('parents.json'), L)) return [null, 'INTERNAL', false];
			return [L, e ?? null, L.ver != before];
		}, now ?? (d.now ? d.now() : time()));
		if (r[1]) return [null, 'INTERNAL'];
		if (r[0][2]) { d.bumpGen(); if (d.afterParents) d.afterParents(); }
		return [r[0][0], r[0][1]];
	}

	// 一条家长命令：远程命令和局域网 POST /doti/cmd 都走这里，回 [state, result]。state：done / rejected / expired，
	// rejected 的 result.reason 是小写的错误码（superseded 是被别处更新的临时安排顶替）。
	// x = { code 路由器编号, by 发起人 openid, at 远程命令的发出时间（云端时间，局域网为 null）, base 改设置的版本（远程命令放在外面）, now }
	const rejected = reason => ['rejected', { reason }];
	const CMDS = {
		today: (a, x) => {
			const L = readJson(etc('parents.json'), null) ?? d.parents.empty();
			const r = today(a, d.parents.indexOf(L, x.by) + 1, x.now, x.at);
			if (r[1] == 'LATE') return ['expired', {}];
			return r[1] ? rejected(r[1] == 'STALE' ? 'superseded' : lc(r[1])) : ['done', {}];
		},
		settings: (a, x) => {
			const m = saveSettings(x.code, { ...a, base: x.base ?? a.base ?? {} }, x.now);
			if (m.err) return rejected(m.err == 'INTERNAL' ? 'internal' : 'bad');
			return ['done', length(m.conflicts) ? { conflicts: m.conflicts } : {}];
		},
		// 下了开 / 关就回报；热点真的开好要十几秒，实际状态随下一次状态（快照）报上去
		wifiToggle: (a) => { const e = wifiToggle(a.key, a.on); return e ? rejected(lc(e)) : ['done', {}]; },
		// 设 WiFi 密码（孩子网络 k1–k3 或家长 WiFi admin）：回报里不带密码
		wifiPw: (a, x) => { const r = setPassword(a.key, a.password, x.code); return r[1] ? rejected(lc(r[1])) : ['done', { ssid: r[0] }]; },
		// 改称呼头像：不带 idx 是改自己的称呼头像；带 idx（名单里第几位，从 1 起）是给别的家人改称呼，头像只能本人换
		profile: (a, x) => {
			const av = a.avatar, other = a.idx != null;
			if (other && (type(a.idx) != 'int' || a.idx < 1 || a.nick == null || av != null)) return rejected('bad');
			if (av != null && d.parents.cleanAvatar(av) == '') return rejected('bad');
			const r = editParents(L => {
				const p = other ? L.parents[a.idx - 1] : null;
				if (other && !p) return 'BAD';
				return d.parents.setProfile(L, other ? p.o : x.by, a.nick != null ? d.parents.cleanNick(a.nick) : null, av)[1];
			}, x.now);
			return r[1] ? rejected(lc(r[1])) : ['done', {}];
		},
	};
	function cmd(t, a, x) {
		const f = CMDS[t];
		return f ? f(type(a) == 'object' ? a : {}, x) : rejected('bad');
	}

	return { netKeys, settingsNow, today, saveSettings, wifiToggle, setPassword, wifiKeys, pwStamp, pwAtOf, editParents, cmd };
};
