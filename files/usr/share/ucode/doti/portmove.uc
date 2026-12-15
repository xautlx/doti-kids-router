// 网口迁移的运行态收尾。调用方先保存 UCI；不根据 DHCP 租约决定成败，也不撤销已保存的归属。
'use strict';
import * as fs from 'fs';

// physical 由顶层注入 doti.port.physical，避免模块互相依赖；本处只收集同一份系统证据。
export function supported(name, opts) {
	const o = opts ?? {}, root = o.sysnet || '/sys/class/net', read = o.read || fs.readfile, exists = o.exists || (p => !!fs.stat(p));
	const d = root + '/' + name;
	return !!o.physical && o.physical(name, { type: read(d + '/type'), device: exists(d + '/device'),
		port: read(d + '/phys_port_name'), switch: read(d + '/phys_switch_id'),
		wireless: exists(d + '/wireless') || exists(d + '/phy80211'), bridge: exists(d + '/bridge'), bond: exists(d + '/bonding') });
};

export function ready(target, opts) {
	const root = opts?.sysnet || '/sys/class/net', exists = opts?.exists || (p => !!fs.stat(p));
	const read = opts?.read || fs.readfile;
	// 成员存在而接口被上次失败的闪断留在 DOWN，也不是完成状态。
	return exists(root + '/' + target.bridge + '/brif/' + target.name) && ((hex(trim(read(root + '/' + target.name + '/flags') ?? '0')) ?? 0) & 1) != 0;
};

export function settle(targets, opts) {
	const o = opts ?? {}, root = o.sysnet || '/sys/class/net', run = o.run || system, read = o.read || fs.readfile;
	const sl = o.sleep || getenv('DOTI_SLEEP') || 'sleep', ip = o.ip || getenv('DOTI_IP') || 'ip';
	if (!length(targets)) return { ok: true };
	if (o.reload !== false && run([o.ubus || 'ubus', '-t', '5', 'call', 'network', 'reload']) != 0) return { ok: false, stage: 'reload' };
	// 所有口共用一个确认窗口，批量还口不会按口数累计等待。
	// 等待用整数秒：部分 BusyBox 编译不带小数 sleep（sleep 0.5 报 invalid number），小数等待会变成零等待
	const exists = o.exists || (p => !!fs.stat(p));
	let missing = [];
	for (let i = 0; i <= 3; i++) {
		missing = filter(targets, t => !exists(root + '/' + t.bridge + '/brif/' + t.name));
		if (!length(missing)) break;
		if (i < 3) run([sl, '1']);
	}
	if (length(missing)) return { ok: false, stage: 'member', port: missing[0].name };
	const blink = [];
	for (let t in targets) {
		// 上一次 up 失败可重试恢复。即使暂时没 carrier，也不能把 DOWN 当成功。
		if (!ready(t, o) && run([ip, 'link', 'set', 'dev', t.name, 'up']) != 0) return { ok: false, stage: 'up', port: t.name };
		if (o.blink !== false && trim(read(root + '/' + t.name + '/carrier') ?? '') == '1') push(blink, t);
	}
	let failed = null;
	// 批量还口同时 down / up，只等一秒；任何一口失败也必须把所有尝试过的口恢复为 up。
	for (let t in blink) if (run([ip, 'link', 'set', 'dev', t.name, 'down']) != 0) failed ??= { ok: false, stage: 'down', port: t.name };
	if (length(blink)) run([sl, '1']);
	for (let t in blink) if (run([ip, 'link', 'set', 'dev', t.name, 'up']) != 0) {
		run([ip, 'link', 'set', 'dev', t.name, 'up']);
		failed = { ok: false, stage: 'up', port: t.name };
	}
	if (failed) return failed;
	for (let t in targets) if (!ready(t, o)) return { ok: false, stage: 'member', port: t.name };
	return { ok: true };
};
