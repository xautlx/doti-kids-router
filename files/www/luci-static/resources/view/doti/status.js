'use strict';
'require view';
'require fs';
'require poll';
'require ui';

// 一点守护状态页：服务状态，加上绑定到微信小程序的两步引导（没绑定时）或打开小程序的码（已绑定时）；管理都在微信小程序「一点守护」里
// 二维码在浏览器里现场画（doti/qrcode.js，MIT），不请求任何外部服务：
//   家长 WiFi：标准 WiFi 二维码，手机相机扫一下就连；小程序：普通链接二维码，微信扫了直接打开小程序的绑定页
var MINI_URL = 'https://doti.top/b/?c=';
var qrLoad = null;

function loadQr() {
	if (window.qrcode) return Promise.resolve();
	if (!qrLoad) qrLoad = new Promise(function(ok) {
		var s = document.createElement('script');
		s.src = L.resource('doti/qrcode.js');
		s.onload = ok; s.onerror = ok;   // 加载不了就不画码，只显示文字
		document.head.appendChild(s);
	});
	return qrLoad;
}

// 颜色都走 CSS 变量，跟着 LuCI 主题的明亮 / 暗黑走；二维码底色始终是白的（暗底上扫不出来）
var CSS = [
	'.dt{--dt-card:#fbfaff;--dt-line:#e3dcff;--dt-ink:#1e1442;--dt-text:#555;--dt-brand:#5b3cf5;--dt-sub:#b9a8ff;',
	'--dt-warn-bg:#fff8e1;--dt-warn-line:#f3dfa2;--dt-warn-ink:#7a5b00;--dt-red:#d6336c;--dt-orange:#d97706;--dt-closed-bg:#fff7f7;--dt-closed-line:#e0b4b4}',
	'.dt.dt-dark{--dt-card:#211d33;--dt-line:#3d3566;--dt-ink:#ece8ff;--dt-text:#bcb6d3;--dt-brand:#a594ff;--dt-sub:#6f5fe0;',
	'--dt-warn-bg:#352b10;--dt-warn-line:#6a5520;--dt-warn-ink:#f0d68f;--dt-red:#ff7aa5;--dt-orange:#f5a524;--dt-closed-bg:#3a2026;--dt-closed-line:#7d3c47}',
	'.dt-warn{background:var(--dt-warn-bg);border:1px solid var(--dt-warn-line);color:var(--dt-warn-ink);border-radius:6px;padding:10px 14px;margin-bottom:14px;line-height:1.9}',
	'.dt-warn-t{font-weight:700;font-size:15px;margin-bottom:4px;color:var(--dt-red)}',
	'.dt .dt-red{color:var(--dt-red)}.dt .dt-orange{color:var(--dt-orange)}.dt .dt-muted{color:var(--dt-text)}',
	'.dt-steps{display:flex;flex-wrap:wrap;align-items:stretch;gap:14px}',
	'.dt-card{flex:1 1 260px;max-width:560px;border:1px solid var(--dt-line);border-radius:10px;padding:12px 16px;background:var(--dt-card);color:var(--dt-ink)}',
	'.dt-card.dt-dim{opacity:.45}',
	'.dt-title{font-weight:700}',
	'.dt-badge{display:inline-block;width:22px;height:22px;line-height:22px;text-align:center;border-radius:50%;background:#5b3cf5;color:#fff;font-size:12px;margin-right:6px}',
	'.dt-row{display:flex;flex-direction:column;align-items:stretch;gap:10px}',
	'.dt-left{flex:0 0 auto;text-align:center}',
	'.dt-tips{font-size:12px;line-height:1.85;color:var(--dt-text);border-top:1px dashed var(--dt-line);padding-top:8px}',
	'.dt-tips b{color:var(--dt-ink)}',
	'.dt-th{display:flex;align-items:center;gap:6px;font-weight:700;color:var(--dt-ink);margin-bottom:2px}',
	'.dt-qi{display:inline-block;width:16px;height:16px;line-height:16px;border-radius:50%;background:var(--dt-ink);color:var(--dt-card);font-size:11px;font-weight:800;text-align:center}',
	'.dt-sh{font-weight:700;color:var(--dt-ink);margin-top:6px;padding-left:6px;border-left:3px solid var(--dt-sub);line-height:1.4}',
	'.dt-lbl{font-size:12px;color:var(--dt-text);white-space:nowrap}.dt-lbl b{color:var(--dt-brand)}.dt-mono{font-family:monospace}',
	'.dt-arrow{flex:0 0 auto;display:flex;align-items:center;font-size:28px;font-weight:800;color:var(--dt-brand)}',
	'.dt-closed{border:1px dashed var(--dt-closed-line);background:var(--dt-closed-bg);border-radius:8px;padding:12px;margin:8px auto;width:180px;height:180px;box-sizing:border-box;display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center}',
	'.dt-qr{margin:8px auto;padding:0;background:#fff;border-radius:8px;box-sizing:content-box;line-height:0}',
	'.dt-steps-l{margin:6px 0 0;padding:0;list-style:none;line-height:1.9}.dt-steps-l li{padding-left:2px}',
	'.dt-log{font-family:monospace;font-size:12px;line-height:1.6;white-space:pre-wrap;background:var(--dt-card);border:1px solid var(--dt-line);border-radius:6px;padding:8px 10px;margin-top:8px;max-height:220px;overflow:auto}',
	'.dt-again{margin-top:10px;padding:10px 12px;border-radius:6px;border:1px solid var(--dt-line)}.dt-again.dt-hot{background:var(--dt-warn-bg);border-color:var(--dt-warn-line);color:var(--dt-warn-ink)}',
	'.dt-bye{margin-top:28px;text-align:right;font-size:12px}.dt-bye a{color:var(--dt-text);text-decoration:underline;cursor:pointer}',
	'.dt-why label{display:block;line-height:2}.dt-why input{margin-right:6px}',
	'.dt-note{width:100%;box-sizing:border-box;min-height:60px}',
	// 窄屏（手机上开后台）两张卡片上下排，箭头转成朝下
	'@media (max-width:640px){.dt-card{flex-basis:100%;max-width:none}.dt-arrow{flex-basis:100%;justify-content:center;transform:rotate(90deg);height:28px}}'
].join('');

function addCss() {
	if (document.getElementById('doti-css')) return;
	document.head.appendChild(E('style', { 'id': 'doti-css' }, CSS));
}

// 主题是不是暗色：bootstrap 主题在 <html> 上标 data-darkmode；别的主题看页面实际背景色的亮度
function isDark() {
	var m = document.documentElement.getAttribute('data-darkmode');
	if (m == 'true') return true;
	if (m == 'false') return false;
	var els = [ document.getElementById('maincontent'), document.body, document.documentElement ];
	for (var i = 0; i < els.length; i++) {
		if (!els[i]) continue;
		var c = (getComputedStyle(els[i]).backgroundColor || '').match(/[\d.]+/g);
		if (!c || (c.length > 3 && +c[3] == 0)) continue;
		return (0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]) < 128;
	}
	return false;
}

// 画成 SVG（放大不糊）；库没加载上就空着
function qr(text, size) {
	var box = E('div', { 'class': 'dt-qr', 'style': 'width:' + size + 'px;height:' + size + 'px' });
	if (window.qrcode) {
		try {
			var q = window.qrcode(0, 'M');
			q.addData(text); q.make();
			// 四周留 4 格白边（二维码标准要求），白边太窄有些手机扫不出来
			var cell = Math.max(2, Math.floor(size / (q.getModuleCount() + 8)));
			box.innerHTML = q.createSvgTag(cell, cell * 4);
			var svg = box.firstChild;
			if (svg) { svg.setAttribute('width', size); svg.setAttribute('height', size); }
		} catch (e) { box.style.display = 'none'; }
	}
	else box.style.display = 'none';
	return box;
}

// WiFi 二维码按安卓系统「分享 WiFi」生成的格式写（S 在前、带空的 P），各家相机、相册扫码都认；特殊字符要转义
function wifiEsc(s) { return String(s).replace(/([\\;,:"])/g, '\\$1'); }

function good(ok, yes, no) { return E('span', { 'style': 'color:' + (ok ? '#2e9e6b' : '#d6336c') + ';font-weight:600' }, ok ? yes : no); }
function row(k, v) { return E('tr', { 'class': 'tr' }, [ E('td', { 'class': 'td left', 'width': '33%' }, k), E('td', { 'class': 'td left' }, v) ]); }
function table(rows) { return E('table', { 'class': 'table' }, rows); }

// 卸载原因（和云端、开发管理的代码一致）
var WHY = [
	[ 'try', '只是试试 / 不需要了' ], [ 'hard', '设置太麻烦、没弄明白怎么用' ], [ 'conn', '小程序连不上路由器 / 绑定不成功' ],
	[ 'slow', '影响上网速度或稳定性' ], [ 'bypass', '孩子能绕过去' ], [ 'feature', '功能不够' ], [ 'perf', '路由器空间或性能不够' ],
	[ 'alt', '要换别的方案' ], [ 'reflash', '要重装或刷机（不是真的不用了）' ], [ 'other', '其他' ]
];
// E() 的子元素只展开一层：嵌套的数组要先摊平，不然会显示成「[object HTMLElement]」
function flat(a) { return a.reduce(function(o, x) { return o.concat(Array.isArray(x) ? flat(x) : [ x ]); }, []); }
function mark(ok) { return ok === true ? '✓ ' : ok === false ? '✗ ' : '… '; }
function stepList(items) {
	return E('ul', { 'class': 'dt-steps-l' }, items.map(function(x) {
		return E('li', { 'class': x.ok === false ? 'dt-red' : '' }, mark(x.ok) + x.msg);
	}));
}

// 运行自检（主程序每 10 分钟查一次）：每一项正常打勾；有问题的标红，后面一句怎么办
var HC_ITEMS = [
	[ 'web', '网页服务', '小程序在家管理要用。可以试试重启路由器；还不行就重新运行一次安装命令' ],
	[ 'nft', '防火墙规则', '孩子网络的限速、屏蔽靠它。可以试试重启路由器；还不行就重新运行一次安装命令' ],
	[ 'mqtt', '门铃组件', '远程管理的操作要靠它及时送到路由器。路由器会在后台自动补装，也可以重新运行一次安装命令' ],
	[ 'wdrv', '无线驱动', '' ],
	[ 'admin', '家长 WiFi', '配好了但没起来。可以在「网络 → 无线」看看无线是不是关着' ],
	[ 'kids', '孩子 WiFi', '有孩子网络没起来。可以在「网络 → 无线」看看无线是不是关着' ]
];
function ago(t) {
	var m = Math.max(0, Math.round((Date.now() / 1000 - t) / 60));
	return m < 1 ? '刚刚' : m < 60 ? m + ' 分钟前' : Math.round(m / 60) + ' 小时前';
}
function when(t) {
	var d = new Date(t * 1000), p = function(n) { return (n < 10 ? '0' : '') + n; };
	return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' + p(d.getHours()) + ':' + p(d.getMinutes());
}
// 「孩子网络」一栏：各孩子网络绑了哪些网口（只读，绑定 / 解绑都在小程序里做）
function netPortsSection(d) {
	var ports = d.ports || [], names = d.netNames || {}, by = {}, i, p, key, keys = [];
	for (i = 0; i < ports.length; i++) {
		p = ports[i];
		if (p.net) {
			if (!by[p.net]) { by[p.net] = []; keys.push(p.net); }
			by[p.net].push(p);
		}
	}
	keys.sort();
	var rows;
	if (!keys.length) {
		rows = [ row('网口绑定', '还没有把网口划给孩子网络') ];
	} else {
		rows = keys.map(function(k) {
			var list = by[k].map(function(x) { return x.n + ' 号网口' + (x.link ? '（插着线）' : '（没插线）'); }).join('、');
			return row(names[k] || k, list);
		});
	}
	return E('div', { 'class': 'cbi-section' }, [ E('h3', {}, '孩子网络'), table(rows) ]);
}
function healthSection(h, inst) {
	if (!h || !Array.isArray(h.bad))
		return E('div', { 'class': 'cbi-section' }, [ E('h3', {}, '运行自检'), E('p', { 'class': 'dt-muted' }, '一点守护启动 3 分钟后开始自检，之后每 10 分钟一次，请稍后刷新。') ]);
	// 后台补装中的组件（一键安装刚装完、或自检发现缺了在补）：橙色，不算问题
	var fixing = function(k) { return Array.isArray(h.fix) && h.fix.indexOf(k) >= 0; };
	var ing = function() { return E('span', { 'class': 'dt-orange', 'style': 'font-weight:600' }, '后台补装中，一般几分钟内装好，不影响现在使用'); };
	var rows = HC_ITEMS.map(function(x) {
		var bad = h.bad.indexOf(x[0]) >= 0, tip = x[2];
		if (fixing(x[0])) return row(x[1], ing());
		if (x[0] == 'wdrv') {
			var drv = h.wdrv || (inst && inst.wdrv) || '';
			tip = '这台路由器的无线驱动是 ' + (drv || '未知') + '（不是开源的 mac80211），一点守护管不了它的 WiFi：家长 WiFi、孩子 WiFi 都出不来。建议换用开源驱动（mt76）的固件，比如 OpenWrt 官方固件或文件名带 ubootmod 的版本';
			return row(x[1], bad ? [ good(false, '', '不支持'), E('div', { 'class': 'dt-muted', 'style': 'margin-top:4px' }, tip) ] : good(true, '正常' + (drv ? '（' + drv + '）' : ''), ''));
		}
		if ((x[0] == 'admin' || x[0] == 'kids') && h.bad.indexOf('wdrv') >= 0) tip = '无线驱动不支持，见上一行';
		return row(x[1], bad ? [ good(false, '', '有问题'), E('div', { 'class': 'dt-muted', 'style': 'margin-top:4px' }, tip) ] : good(true, '正常', ''));
	});
	var udpOk = !Array.isArray(h.opt) || h.opt.indexOf('udp') < 0;
	rows.push(row('电脑版微信通道（可选）', fixing('udp') ? ing() : udpOk ? good(true, '正常', '') : E('span', { 'class': 'dt-orange', 'style': 'font-weight:600' }, '没装上，只影响电脑版微信在家管理，手机不受影响')));
	// 验签组件：新升级程序没有它只是慢（可选，橙色）；老升级程序（2.2.0 以前）没有它升级不了（算在问题里，红色）
	var sigBad = h.bad.indexOf('usign') >= 0, sigOpt = Array.isArray(h.opt) && h.opt.indexOf('usign') >= 0;
	rows.push(row('在线升级验签组件 usign（可选）', fixing('usign') ? ing() : sigBad
		? [ good(false, '', '有问题'), E('div', { 'class': 'dt-muted', 'style': 'margin-top:4px' }, '没装上，这台的升级程序是老版本，没有它在线升级用不了。重新运行一次安装命令会装上新的升级程序') ]
		: sigOpt ? E('span', { 'class': 'dt-orange', 'style': 'font-weight:600' }, '没装上，在线升级照常，用一点守护自带的验签（慢一些），后台会自动再补装')
		: good(true, '正常', '')));
	if (inst && inst.at) {
		var src = inst.via == 'mirror' ? '依赖从国内镜像补装' : inst.via == 'sys' ? '依赖从系统自带的软件源补装' : '依赖本来就齐';
		if (inst.st == 'run') rows.push(row('这次安装', E('span', { 'class': 'dt-orange', 'style': 'font-weight:600' }, when(inst.at) + ' 开始，没装完（安装过程中断了），建议重新运行一次安装命令')));
		else rows.push(row('这次安装', when(inst.at) + '，' + (inst.t1 != null ? inst.t1 + ' 秒后可以绑定，' : '') + '用时 ' + (inst.dur || 0) + ' 秒，' + src +
			(inst.t2 != null ? '；可选组件 ' + inst.t2 + ' 秒时在后台都补齐了' : '')));
	}
	var n = h.bad.length;   // 补装中的不在 bad 里
	return E('div', { 'class': 'cbi-section' }, [
		E('h3', {}, '运行自检'),
		E('p', {}, [ n ? good(false, '', n + ' 项有问题，下面标红的是原因和办法') : good(true, '各项都正常', ''), E('span', { 'class': 'dt-muted' }, '（' + ago(h.at) + '检查）') ]),
		table(rows)
	]);
}

// 二维码下面的说明：「家长 WiFi：DOTI-xxxx-ADMIN」「微信小程序：一点守护」
function qrLabel(k, v, mono) {
	return E('div', { 'class': 'dt-lbl' }, [ k, E('b', mono ? { 'class': 'dt-mono' } : {}, v) ]);
}
// 小提示的标题：前面一个圆圈问号小图标
function tipHead() {
	return E('div', { 'class': 'dt-th' }, [
		E('span', { 'class': 'dt-qi' }, '?'),
		'小提示'
	]);
}
// 小提示里的分段小标题
function subHead(t) { return E('div', { 'class': 'dt-sh' }, t); }

// 一步一张卡片：标题在上，中间二维码（或重新开放），下面小提示
function step(n, title, left, tips, dim) {
	return E('div', { 'class': 'dt-card' + (dim ? ' dt-dim' : '') }, [
		E('div', { 'class': 'dt-title' }, [ E('span', { 'class': 'dt-badge' }, '' + n), title ]),
		E('div', { 'class': 'dt-row' }, [
			E('div', { 'class': 'dt-left' }, left),
			E('div', { 'class': 'dt-tips' }, tips)
		])
	]);
}

return view.extend({
	load: function() {
		return Promise.all([ fs.exec_direct('/usr/sbin/doti', [ 'info' ], 'json').catch(function() { return null; }), loadQr() ]).then(function(r) { return r[0]; });
	},

	reopen: function() {
		var self = this;
		return fs.exec('/usr/sbin/doti', [ 'reopen' ]).then(function(r) {
			if (r.code != 0) ui.addNotification(null, E('p', {}, '没能重新开放：' + ((r.stdout || '') + (r.stderr || '')).trim()));
			return self.load().then(function(x) { self.box.replaceChildren(self.body(x)); });
		});
	},

	// ---------- 维护：一键修复、重新安装、卸载（都在路由器上后台跑，页面每 2 秒取一次进度） ----------
	busy: function(d) {
		var j = (d && d.jobs) || {};
		return [ 'repair', 'reinstall', 'uninstall' ].filter(function(k) { return j[k] && j[k].st == 'run'; })[0] || null;
	},
	refresh: function() {
		var self = this;
		return this.load().then(function(x) {
			if (x) { self.last = x; self.lost = 0; }
			else self.lost = (self.lost || 0) + 1;
			self.box.replaceChildren(self.body(self.byeWait ? x : (x || self.last)));
			if (self.theme) self.theme();
			self.fast();
		});
	},
	// 有活在跑就 2 秒刷新一次；重装、卸载时网页服务会断一下，取不到就接着等
	fast: function() {
		var self = this, d = this.last;
		if (this.fastT) return;
		if (!this.busy(d) && !(this.byeWait && !this.byeDone)) return;
		this.fastT = setTimeout(function() { self.fastT = null; self.refresh(); }, 2000);
	},
	start: function(cmd) {
		var self = this;
		return fs.exec('/usr/sbin/doti', [ cmd ]).then(function(r) {
			var o = {}; try { o = JSON.parse(r.stdout || '{}'); } catch (e) {}
			if (!o.ok) ui.addNotification(null, E('p', {}, o.error == 'BUSY' ? '上一件事还没做完，请稍等' : '没能开始：' + ((r.stdout || '') + (r.stderr || '')).trim()));
			return self.refresh();
		});
	},
	repair: function() { return this.start('repair'); },
	reinstallAsk: function() {
		var self = this;
		ui.showModal('重新安装一点守护', [
			E('p', {}, '会下载安装最新版本，设置、家长、编号都保留，不用重新绑定，大约 2–5 分钟。'),
			E('p', { 'class': 'dt-muted' }, '安装时网页服务会重启，页面可能断开几秒，会自动重新连上；请不要断电。'),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'cbi-button', 'click': ui.hideModal }, '先不装'), ' ',
				E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { ui.hideModal(); self.start('reinstall'); } }, '重新安装')
			])
		]);
	},
	maint: function(d) {
		var j = d.jobs || {}, rp = j.repair, ri = j.reinstall, busy = this.busy(d), out = [];
		out.push(E('div', {}, [
			E('button', { 'class': 'cbi-button cbi-button-action', 'disabled': busy ? '' : null, 'click': ui.createHandlerFn(this, 'repair') }, '一键修复'),
			E('span', { 'class': 'dt-muted', 'style': 'margin-left:10px' }, '补装缺的组件、重启一点守护、检查升级程序并马上检查升级，再自检一次，几秒到一两分钟')
		]));
		if (rp && rp.st != 'lost') {
			var steps = (rp.steps || []).slice();
			if (rp.st == 'run') steps.push({ ok: null, msg: '正在修复…' });
			out.push(stepList(steps));
			if (rp.st == 'done') {
				var bad = (rp.steps || []).some(function(x) { return x.ok === false; });
				out.push(E('div', { 'class': 'dt-again' + (bad ? ' dt-hot' : '') }, [
					bad ? '修复后还有问题。可以重新安装一点守护（下载安装最新版本，设置、家长、编号都保留，不用重新绑定），大约 2–5 分钟。' : '还有问题？可以重新安装一点守护（设置、家长、编号都保留）。',
					' ', E('button', { 'class': 'cbi-button' + (bad ? ' cbi-button-action' : ''), 'disabled': busy ? '' : null, 'click': ui.createHandlerFn(this, 'reinstallAsk') }, '重新安装')
				]));
			}
		}
		if (ri && ri.st != 'lost') {
			var head = ri.st == 'run' ? '重新安装中…（页面可能断开几秒，会自动重新连上；请不要断电）'
				: ri.rc === 0 ? '✓ 重新安装完成' : ri.rc === -1 ? '✗ 没下载到安装脚本，请检查路由器能不能上网' : '✗ 没装成，详细日志在 /tmp/doti-reinstall.log';
			out.push(E('div', { 'style': 'margin-top:10px;font-weight:600', 'class': ri.st == 'done' && ri.rc !== 0 ? 'dt-red' : '' }, head));
			if ((d.reinstallLog || []).length) out.push(E('div', { 'class': 'dt-log' }, d.reinstallLog.join('\n')));
		}
		if (this.lost) out.push(E('div', { 'class': 'dt-orange', 'style': 'margin-top:8px' }, '连接断开，正在重新连接…'));
		return E('div', { 'class': 'cbi-section' }, [ E('h3', {}, '维护'), E('div', {}, out) ]);
	},
	byeAsk: function() {
		var self = this;
		return fs.exec_direct('/usr/sbin/doti', [ 'byeinfo' ], 'json').catch(function() { return {}; }).then(function(b) {
			var w = (b && b.wifi) || [], code = (self.last && self.last.code) || 'XXXX';
			var named = w.filter(function(x) { return x.to; }), names = named.map(function(x) { return x.to; });
			var wifiLine = named.length ? [ '家长 WiFi 改回原来的名字 ', E('b', {}, names.join('、')), '、去掉密码（和装之前一样），家里设备要重新连；' ]
				: w.length ? '家长 WiFi 保留现在的名字、去掉密码，可以在「网络 → 无线」里改名；'
				: '一点守护新建的家长 WiFi 删掉，原来的 WiFi 不动；';
			var root = b && b.root, rootLine = root == 'other' ? '后台登录密码是你自己设的，不变。'
				: root == 'preinstall' ? '路由器后台登录密码改回出厂默认密码。'
				: [ '路由器后台登录密码', E('b', {}, '恢复为空'), '，连上 WiFi 的人都能进后台。' ];
			var boxes = WHY.map(function(x) { return E('label', {}, [ E('input', { 'type': 'checkbox', 'value': x[0] }), x[1] ]); });
			var note = E('textarea', { 'class': 'cbi-input-textarea dt-note', 'maxlength': 200, 'placeholder': '还想说的（可以不填，最多 200 字）' });
			ui.showModal('卸载一点守护', [
				E('p', {}, '卸载后：'),
				E('ul', {}, [
					E('li', {}, '孩子 WiFi（DOTI-' + code + '-01、02、03）和它们的网段删掉，孩子设备要改连别的 WiFi；'),
					E('li', {}, wifiLine),
					E('li', {}, '上网不再受管：没有时长、睡觉时间、屏蔽名单；'),
					E('li', {}, '家长手机里的小程序还能看到这台，但连不上，可以在小程序里删掉。')
				]),
				E('div', { 'class': 'dt-warn' }, [
					E('div', { 'class': 'dt-warn-t' }, '⚠ 注意安全'),
					E('div', {}, flat([ '卸载后会恢复到安装前的样子——',
						named.length || w.length ? [ 'WiFi ', E('b', {}, (names.length ? names : w.map(function(x) { return x.now; })).join('、') + ' 没有密码'), '，附近的人都能连上；' ] : '',
						rootLine ])),
					E('div', {}, '建议卸载后尽快在「网络 → 无线」给 WiFi 设密码、在「系统 → 管理权」设后台登录密码。')
				]),
				E('p', { 'style': 'margin-top:10px;font-weight:600' }, '方便说说为什么卸载吗？（可多选，不选也能卸载）'),
				E('div', { 'class': 'dt-why' }, boxes),
				note,
				E('div', { 'class': 'right', 'style': 'margin-top:10px' }, [
					E('button', { 'class': 'cbi-button', 'click': ui.hideModal }, '取消'), ' ',
					E('button', { 'class': 'cbi-button cbi-button-negative', 'click': function() {
						var why = boxes.map(function(l) { return l.firstChild; }).filter(function(i) { return i.checked; }).map(function(i) { return i.value; });
						self.byeTo = names.length ? names.join('、') : '';
						ui.hideModal();
						self.bye(why.join(','), (note.value || '').slice(0, 200));
					} }, '确认卸载')
				])
			]);
		});
	},
	bye: function(why, note) {
		var self = this;
		return fs.exec('/usr/sbin/doti', [ 'uninstall', why, note ]).then(function(r) {
			var o = {}; try { o = JSON.parse(r.stdout || '{}'); } catch (e) {}
			if (!o.ok) { ui.addNotification(null, E('p', {}, o.error == 'BUSY' ? '上一件事还没做完，请稍等' : '没能开始卸载：' + ((r.stdout || '') + (r.stderr || '')).trim())); return; }
			self.byeWait = 1; self.byeAt = Date.now();
			self.box.replaceChildren(self.byeView(false));
			self.fast();
		});
	},
	// 卸载进度：程序包卸掉后读不到状态了，就算卸好
	byeView: function(done) {
		var to = this.byeTo;
		return E('div', { 'class': 'cbi-section' }, done ? [
			E('h3', {}, '已卸载'),
			E('p', {}, '谢谢用过一点守护。想再装随时可以，打开 doti.top 复制一键安装命令。'),
			E('p', {}, flat([ 'WiFi 正在重启，这台电脑或手机如果连的是家长 WiFi，会断开，请重新连上', to ? [ ' ', E('b', {}, to), '（没有密码）' ] : '', '。记得给 WiFi 和后台设密码。' ]))
		] : [
			E('h3', {}, '正在卸载…'),
			stepList([ { ok: null, msg: '告诉云端（含卸载原因）、撤掉孩子 WiFi 和网段、还原家长 WiFi 和后台密码、卸载程序包' } ]),
			E('p', { 'class': 'dt-muted' }, 'WiFi 会重启，这台电脑或手机如果连的是家长 WiFi，会断开，请重新连上。')
		]);
	},

	// 绑定到微信小程序：没绑定时两步（家长 WiFi 开着时第 1 步给 WiFi 码，关了给「重新开放」）；绑定后只留打开小程序的码
	bind: function(d) {
		var mini = MINI_URL + encodeURIComponent(d.code || '');
		if (d.parents)
			return E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '用小程序管理'),
				E('div', { 'style': 'display:flex;align-items:center;flex-wrap:wrap;gap:16px' }, [
					E('div', { 'style': 'flex:0 0 auto;text-align:center' }, [ qr(mini, 160), qrLabel('微信小程序：', '一点守护') ]),
					E('div', { 'style': 'line-height:2' }, [
						E('div', {}, '用微信扫码打开「一点守护」'),
						E('div', {}, '在家直接管，出门在外也能管；要再加家人，在小程序「家人」里邀请'),
						E('div', { 'class': 'dt-muted' }, '扫不了码也可以在微信里搜索小程序「一点守护」')
					])
				])
			]);
		var left = d.claimLeft || 0, open = left > 0, name = d.parentWifi || '家长 WiFi';
		var tip = function(t) { return E('div', {}, t); };
		var first = open
			? step(1, '手机连上家长 WiFi', [
				qr('WIFI:S:' + wifiEsc(d.parentWifi || '') + ';T:nopass;P:;;', 180),
				qrLabel('家长 WiFi：', name, true)
			], [
				tipHead(),
				subHead('两种连接方式'),
				tip('1. 苹果手机可直接使用相机扫上方二维码；安卓手机可尝试用下滑弹出的「控制中心」里的「扫一扫」'),
				tip('2. 在手机「设置 → WLAN」里找到 ' + name + ' 热点，无需密码，点一下就能连'),
				subHead('开放剩余时间'),
				tip([ '还剩 ', E('b', { 'class': 'dt-orange' }, Math.ceil(left / 60) + ' 分钟'), ' 自动关闭，没绑定时只开 30 分钟' ])
			])
			: step(1, '手机连上家长 WiFi', [
				E('div', { 'class': 'dt-closed' }, [
					E('div', { 'style': 'font-weight:600' }, '家长 WiFi 已关闭'),
					E('button', { 'class': 'cbi-button cbi-button-action', 'style': 'margin-top:10px', 'click': ui.createHandlerFn(this, 'reopen') }, '重新开放 30 分钟')
				]),
				qrLabel('家长 WiFi：', name, true)
			], [
				tipHead(),
				tip('· 没绑定时家长 WiFi 只开 30 分钟，免得被别人连上'),
				tip('· 点上方按钮再开 30 分钟；断电重开路由器也一样')
			]);
		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, '还差一步：绑定到微信小程序'),
			E('div', { 'class': 'dt-steps' }, [
				first,
				E('div', { 'class': 'dt-arrow' }, '→'),
				step(2, '用微信扫码绑定当前设备', [ qr(mini, 180), qrLabel('微信小程序：', '一点守护') ], open ? [
					tipHead(),
					subHead('扫码快捷操作'),
					tip([ '· 手机先连上家长 WiFi ' + name + ' 热点后，用', E('b', {}, '微信「扫一扫」'), '上方二维码' ]),
					tip('· 微信扫码会自动打开「一点守护」小程序，确认家长 WiFi 新密码，一键绑定当前路由器'),
					subHead('手工搜索操作'),
					tip('也可以直接在微信里搜索小程序「一点守护」，按照指引操作设备绑定')
				] : [ tipHead(), tip('· 先完成第 1 步') ], !open)
			])
		]);
	},

	body: function(d) {
		if (this.byeWait) { if (!d) this.byeDone = true; return this.byeView(!!this.byeDone); }
		if (!d)
			return E('div', { 'class': 'cbi-section' }, E('p', {}, '读不到一点守护的状态，请确认软件包已经装好。'));
		var wifi = d.parentWifi || '—';
		if (!d.parents && d.parentWifi) wifi += (d.claimLeft > 0 ? '（开放中，不用密码）' : '（已关闭，没绑定时只开 30 分钟）');
		return E('div', {}, [
			// root 临时密码放在最上面，进后台第一眼就能看到
			d.rootTemp ? E('div', { 'class': 'dt-warn' }, [
				E('div', { 'class': 'dt-warn-t' }, '关于 root 密码的安全设置'),
				E('div', {}, [ '为了便于接下来操作设备绑定，会临时无密码开放 30 分钟的「一点守护」家长 WiFi 热点。「一点守护」程序检测到当前 OpenWrt 系统为默认 root 空密码，为了防止他人连接热点后 SSH 访问管理端进行操作，无密码家长 WiFi 热点开放期间会临时把 root 密码设置为 ', E('b', { 'class': 'dt-red' }, d.rootTemp), '。30 分钟未完成绑定，家长 WiFi 热点会自动关闭，root 密码自动恢复默认空密码；完成设备绑定后，root 密码会自动同步设置为家长 WiFi 热点新密码，确保安全的同时也方便你统一登录管理。建议尽快按照如下步骤完成设备绑定，减少无密码家长 WiFi 热点开放时间，避免被他人连接蹭网。' ])
			]) : '',
			d.code ? this.bind(d) : '',
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '服务状态'),
				table([
					row('一点守护服务', good(d.running, '运行中', '没在运行')),
					row('主程序版本', d.version ? d.version + (d.released ? '（' + d.released + '）' : '') : '—'),
					row('路由器编号', d.code || '—'),
					row('家长 WiFi', wifi),
					row('绑定', d.parents ? good(true, '已绑定，' + d.parents + ' 位家人', '') : '还没绑定')
				])
			]),
			netPortsSection(d),
			healthSection(d.health, d.install),
			this.maint(d),
			E('div', { 'class': 'dt-bye' }, E('a', { 'click': ui.createHandlerFn(this, 'byeAsk') }, '卸载一点守护'))
		]);
	},

	render: function(d) {
		var self = this;
		addCss();
		this.box = E('div', { 'class': 'dt' }, this.body(d));
		// 主题样式加载完才看得出明暗：页面挂上后判断一次，之后每次刷新再对一次（切换主题、跟随系统）
		var theme = function() { self.box.classList.toggle('dt-dark', isDark()); };
		this.theme = theme; this.last = d;
		this.fast();
		requestAnimationFrame(theme);
		// bootstrap 主题跟随系统时会改 <html data-darkmode>，跟着变
		if (window.MutationObserver) new MutationObserver(theme).observe(document.documentElement, { attributes: true, attributeFilter: [ 'data-darkmode' ] });
		// 30 秒刷新一次：剩余分钟、绑定好了以后换成已绑定的样子
		poll.add(function() { return self.refresh(); }, 30);
		return E('div', {}, [
			E('h2', {}, '一点守护'),
			E('div', { 'class': 'cbi-map-descr' }, '孩子上网时间管理：孩子网络用一会儿、慢一会儿，到点只限速不断网。上网规则、家人、上网记录都在微信小程序「一点守护」里管理。'),
			this.box
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
