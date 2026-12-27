'use strict';
'require view';
'require fs';
'require poll';
'require ui';

// 一点守护状态页：服务状态，加上绑定到微信小程序的两步引导（没绑定时）或打开小程序的码（已绑定时）；上网规则、家人、上网记录都在微信小程序「一点守护」里，维护类操作收在「高级管理」里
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
	'.dt-danger{margin-bottom:14px;line-height:1.9}.dt-danger .dt-warn-t{color:#a32638;font-weight:700;font-size:15px;margin-bottom:4px}.dt.dt-dark .dt-danger .dt-warn-t{color:#ff9db8}',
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
	// 绑定前的三句话：放在两步卡片上面，先把「要不要钱、为什么要小程序、不想用怎么办」说清楚
	'.dt-ease{margin:2px 0 14px;padding:10px 14px;border-radius:10px;border:1px solid var(--dt-line);background:var(--dt-card);color:var(--dt-ink);line-height:1.9}.dt-ease b{color:var(--dt-brand)}',
	// 页首主标题用门户主 logo（明 / 暗两份随包，跟主题切换；加载不了显示 alt 文字）
	'.dt-logo{height:34px;display:block;margin:2px 0 10px}',
	// 高级管理：默认收起，点开才显示维护操作；有活在跑或卸载中自动展开
	'.dt-adv{margin-top:4px}.dt-adv summary{cursor:pointer;font-weight:700;color:var(--dt-ink);line-height:2}.dt-adv[open]{padding-bottom:4px}',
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

// 卸载原因（和云端、开发管理的代码一致；页面只列这 5 项，以前用过的代码统计端仍可显示）
var WHY = [
	[ 'try', '只是好奇安装试一下，目前暂时还用不上' ], [ 'conn', '小程序连不上路由器、绑定不成功' ], [ 'hard', '设置太麻烦、没弄明白怎么用' ],
	[ 'perf', '路由器空间或性能不够，无法正常安装运行' ], [ 'other', '其他' ]
];
// E() 的子元素只展开一层：嵌套的数组要先摊平，不然会显示成「[object HTMLElement]」
function flat(a) { return a.reduce(function(o, x) { return o.concat(Array.isArray(x) ? flat(x) : [ x ]); }, []); }
function mark(ok) { return ok === true ? '✓ ' : ok === false ? '✗ ' : '… '; }
// 版本 a 比 b 低（按点分开逐段比数字，2.4.4 < 2.4.4.4）
function vlt(a, b) {
	var x = String(a).split('.'), y = String(b).split('.');
	for (var i = 0; i < Math.max(x.length, y.length); i++) {
		var p = +(x[i] || 0), q = +(y[i] || 0);
		if (p != q) return p < q;
	}
	return false;
}

function stepList(items) {
	return E('ul', { 'class': 'dt-steps-l' }, items.map(function(x) {
		return E('li', { 'class': x.ok === false ? 'dt-red' : '' }, mark(x.ok) + x.msg);
	}));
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

	// ---------- 高级管理：一键修复、重新安装、卸载（都在路由器上后台跑，页面每 2 秒取一次进度） ----------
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
		return fs.exec('/usr/sbin/doti', [ cmd, 'luci' ]).then(function(r) {
			var o = {}; try { o = JSON.parse(r.stdout || '{}'); } catch (e) {}
			if (!o.ok) ui.addNotification(null, E('p', {}, o.error == 'BUSY' ? '上一件事还没做完，请稍等' : '没能开始：' + ((r.stdout || '') + (r.stderr || '')).trim()));
			return self.refresh();
		});
	},
	repair: function() { this.rpShow = true; return this.start('repair'); },
	reinstallAsk: function() {
		var self = this;
		ui.showModal('重新安装一点守护', [
			E('p', {}, '会下载最新版本重新安装（已是最新版本时只检查并补齐组件），设置、家长、编号都保留，不用重新绑定，大约 2–5 分钟。'),
			E('p', { 'class': 'dt-muted' }, '安装时网页服务会重启，页面可能断开几秒，会自动重新连上。'),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'cbi-button', 'click': ui.hideModal }, '先不装'), ' ',
				E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { ui.hideModal(); self.riShow = true; self.start('reinstall'); } }, '重新安装')
			])
		]);
	},
	maint: function(d) {
		var j = d.jobs || {}, rp = j.repair, ri = j.reinstall, busy = this.busy(d), out = [];
		out.push(E('div', {}, [
			E('button', { 'class': 'cbi-button cbi-button-action', 'disabled': busy ? '' : null, 'click': ui.createHandlerFn(this, 'repair') }, '程序自检'),
			E('span', { 'class': 'dt-muted', 'style': 'margin-left:10px' }, '检查一点守护运行是否正常，发现问题自动修好，顺便看看有没有新版本。几秒到一两分钟')
		]));
		// 自检结果只显示当次：这一页里跑过或正在跑才显示，刷新页面后不回放，要看就再点一次
		if (rp && rp.st == 'run') this.rpShow = true;
		if (rp && (rp.st == 'run' || (rp.st != 'lost' && this.rpShow))) {
			var steps = (rp.steps || []).slice();
			if (rp.st == 'run') steps.push({ ok: null, msg: '正在自检并修复…' });
			out.push(stepList(steps));
			if (rp.st == 'done') {
				var bad = (rp.steps || []).some(function(x) { return x.ok === false; });
				out.push(E('div', { 'class': 'dt-again' + (bad ? ' dt-hot' : '') },
					bad ? '自检发现的问题没能都修好。可用下方「重新安装」装上最新版本、补齐组件。' : '自检完成。仍有问题？可用下方「重新安装」。'));
			}
		}
		out.push(E('div', { 'style': 'margin-top:14px' }, [
			E('button', { 'class': 'cbi-button', 'disabled': busy ? '' : null, 'click': ui.createHandlerFn(this, 'reinstallAsk') }, '重新安装'),
			E('span', { 'class': 'dt-muted', 'style': 'margin-left:10px' }, '什么情况下用：页面功能异常、程序自检后仍有问题、在线升级反复失败，或想确保回到最新版本。会下载最新版本重新安装（已是最新版本时只检查并补齐组件），设置、家长、编号都保留，不用重新绑定；大约 2–5 分钟，期间网页服务会重启，页面断开几秒会自动重新连上。')
		]));
		// 重新安装的进度和结果同样只显示当次：这一页里点过或正在装才显示，刷新页面后不回放旧结果（装的时候网页服务重启、页面自动重连不算刷新）
		if (ri && ri.st == 'run') this.riShow = true;
		if (ri && (ri.st == 'run' || (ri.st != 'lost' && this.riShow))) {
			var head = ri.st == 'run' ? '重新安装中…（页面可能断开几秒，会自动重新连上）'
				: ri.rc === 0 ? (ri.to && ri.to == ri.from ? '✓ 已是最新版本 ' + ri.to + '，检查过了，一切正常'
					: ri.to && ri.from && vlt(ri.to, ri.from) ? '✓ 已换成线上正式版 ' + ri.to + '（原来是 ' + ri.from + '，比线上新）'
					: '✓ 重新安装完成' + (ri.to ? '，现在是 ' + ri.to + (ri.from ? '（原来是 ' + ri.from + '）' : '') : ''))
				: ri.rc === -1 ? '✗ 没下载到安装脚本，请检查路由器能不能上网'
				: '✗ 没装成' + (ri.why ? '：' + ri.why : '，详细日志在 /tmp/doti-reinstall.log');
			out.push(E('div', { 'style': 'margin-top:10px;font-weight:600', 'class': ri.st == 'done' && ri.rc !== 0 ? 'dt-red' : '' }, head));
			if ((d.reinstallLog || []).length) out.push(E('div', { 'class': 'dt-log' }, d.reinstallLog.join('\n')));
		}
		if (this.lost) out.push(E('div', { 'class': 'dt-orange', 'style': 'margin-top:8px' }, '连接断开，正在重新连接…'));
		return E('div', {}, out);
	},
	// 高级管理：默认收起，点开才显示程序自检、重新安装、卸载；有活在跑或卸载中自动展开
	adv: function(d) {
		var self = this;
		var det = E('details', { 'class': 'dt-adv' });
		det.open = !!(this.busy(d) || this.byeWait || this.advOpen);
		det.addEventListener('toggle', function() { self.advOpen = det.open; });
		det.appendChild(E('summary', {}, [ '高级管理', E('span', { 'class': 'dt-muted', 'style': 'font-weight:400;margin-left:8px' }, '程序自检 · 重新安装 · 卸载程序') ]));
		det.appendChild(this.maint(d));
		det.appendChild(E('div', { 'style': 'margin-top:16px;border-top:1px dashed var(--dt-line);padding-top:10px' }, [
			E('a', { 'class': 'dt-red', 'style': 'text-decoration:underline;cursor:pointer', 'click': ui.createHandlerFn(this, 'byeAsk') }, '卸载程序'),
			E('span', { 'class': 'dt-muted', 'style': 'margin-left:10px' }, '大部分问题「程序自检」或「重新安装」就能修好；卸载后孩子的上网就不再受管了。')
		]));
		return E('div', { 'class': 'cbi-section' }, det);
	},
	byeAsk: function() {
		var self = this;
		var w = [], named = [], names = [];
		var boxes = WHY.map(function(x) { return E('label', {}, [ E('input', { 'type': 'checkbox', 'value': x[0] }), ' ', x[1] ]); });
		var note = E('textarea', { 'class': 'cbi-input-textarea dt-note', 'maxlength': 200, 'placeholder': '还想说的（最多 200 字）' });
		// 至少选一项原因或写两句才能卸载；勾「其他」时聚焦输入框
		var picked = function() { return boxes.map(function(l) { return l.firstChild; }).filter(function(i) { return i.checked; }).map(function(i) { return i.value; }); };
		boxes.forEach(function(l) {
			l.firstChild.addEventListener('change', function(ev) {
				if (ev.target.checked && ev.target.value == 'other') note.focus();
			});
		});
		var hint = E('p', { 'style': 'display:none;font-weight:600;margin-top:8px;color:#d97706' }, '请勾选或写两句即可，感谢您的理解与支持，我们会不断改进，期待与您再次相见。');
		// 警示区等 byeinfo 查完再整块显示（避免先出一句再抖动补全）；确认按钮在警示显示后才可点，防止没看提示就卸载
		var byeBtn = E('button', { 'class': 'cbi-button cbi-button-negative', 'disabled': '', 'click': function() {
			var why = picked(), noteV = (note.value || '').trim();
			if (!why.length && noteV.length < 2) { hint.style.display = ''; return; }
			self.byeTo = names.length ? names.join('、') : '';
			ui.hideModal();
			self.bye(why.join(','), noteV.slice(0, 200));
		} }, '确认卸载');
		var waitTip = E('span', { 'class': 'dt-muted', 'style': 'margin-left:10px' }, '正在检查卸载影响…');
		var warnBody = E('div', {}, '卸载后会恢复到安装前的样子。');
		var warn = E('div', { 'class': 'dt-danger', 'style': 'display:none;margin-top:12px' }, [
			E('div', { 'class': 'dt-warn-t' }, '⚠ 网络安全提示'),
			warnBody,
			E('div', {}, '建议卸载后尽快在「网络 → 无线」给 WiFi 设密码、在「系统 → 管理权」设后台登录密码。')
		]);
		fs.exec_direct('/usr/sbin/doti', [ 'byeinfo' ], 'json').then(function(b) {
			w = (b && b.wifi) || [];
			named = w.filter(function(x) { return x.to; }); names = named.map(function(x) { return x.to; });
			var root = b && b.root, rootLine = root == 'other' ? '后台登录密码是您自己设的，不变。'
				: root == 'preinstall' ? '路由器后台登录密码改回出厂默认密码。'
				: [ '路由器后台登录密码', E('b', {}, '恢复为空'), '，连上 WiFi 的人都能进后台。' ];
			warnBody.replaceChildren.apply(warnBody, flat([ '卸载后会恢复到安装前的样子——',
				named.length || w.length ? [ 'WiFi ', E('b', {}, (names.length ? names : w.map(function(x) { return x.now; })).join('、') + ' 没有密码'), '，附近的人都能连上；' ] : '',
				rootLine ]));
			warn.style.display = '';
			byeBtn.disabled = false; waitTip.style.display = 'none';
		}).catch(function() { warn.style.display = ''; byeBtn.disabled = false; waitTip.style.display = 'none'; });
		ui.showModal('卸载一点守护', [
			E('p', { 'style': 'margin-top:10px;font-weight:600' }, '耽误您一点点时间，麻烦告诉我们卸载原因，匿名用于改进产品（可多选）：'),
			E('div', { 'class': 'dt-why' }, boxes),
			note,
			hint,
			E('div', { 'class': 'right', 'style': 'margin-top:10px' }, [
				E('button', { 'class': 'cbi-button', 'click': ui.hideModal }, '取消'), ' ',
				byeBtn,
				waitTip
			]),
			warn
		]);
	},
	bye: function(why, note) {
		var self = this;
		return fs.exec('/usr/sbin/doti', [ 'uninstall', why, note, 'luci' ]).then(function(r) {
			var o = {}; try { o = JSON.parse(r.stdout || '{}'); } catch (e) {}
			if (!o.ok) { ui.addNotification(null, E('p', {}, o.error == 'BUSY' ? '上一件事还没做完，请稍等' : '没能开始卸载：' + ((r.stdout || '') + (r.stderr || '')).trim())); return; }
			self.byeWait = 1; self.byeAt = Date.now(); self.byeFail = null;
			self.box.replaceChildren(self.byeView(false));
			self.fast();
		});
	},
	// 卸载没成功：程序包还在（状态还读得到），后台任务已结束但退出码不是 0，或进程中途没了
	byeFailed: function(d) {
		var u = d && d.jobs && d.jobs.uninstall;
		return !!u && ((u.st == 'done' && u.rc !== 0) || u.st == 'lost');
	},
	byeFailView: function(d) {
		var self = this, run = !!(d && d.running);
		return E('div', { 'class': 'cbi-section' }, [
			E('h3', { 'class': 'dt-red' }, '没卸载成功'),
			E('p', {}, '一点守护还装在路由器上，' + (run ? '孩子网络照常管理。' : '但程序没在运行，可以先点「返回」再用「程序自检」恢复。') +
				'想卸载可以再试一次；还是不行的话，详细日志在路由器的 /tmp/doti-uninstall.log，可以发给我们看看。'),
			E('div', { 'style': 'margin-top:14px' }, [
				E('button', { 'class': 'cbi-button cbi-button-action', 'click': ui.createHandlerFn(this, 'byeAsk') }, '重新卸载'), ' ',
				E('button', { 'class': 'cbi-button', 'click': function() { self.byeFail = null; return self.refresh(); } }, '返回')
			])
		]);
	},
	// 卸载进度：程序包卸掉后读不到状态了，就算卸好
	byeView: function(done) {
		// to：卸载后还原成的 WiFi 名（装之前就有的那个）；装之前 WiFi 是关着的就没有，不提连回哪个
		var to = this.byeTo;
		return E('div', { 'class': 'cbi-section' }, done ? [
			E('h3', {}, '已卸载'),
			E('p', {}, '一点守护加的 WiFi 和网络设置都已还原。'),
			E('p', {}, flat([ to ? [ '原来的 WiFi「', E('b', {}, to), '」现在没有密码，记得在「网络 → 无线」设个密码，' ] : '', '后台登录密码在「系统 → 管理权」设置。' ])),
			E('p', {}, '谢谢您用过一点守护，想回来时打开 doti.top 复制一键安装命令。'),
			E('div', { 'style': 'margin-top:14px' }, [
				E('button', { 'class': 'cbi-button cbi-button-action', 'click': function() { location.href = L.url(''); } }, '返回路由器管理首页')
			])
		] : [
			E('h3', {}, '正在卸载…'),
			E('p', { 'class': 'dt-muted' }, flat([ 'WiFi 会重启一下。这台电脑或手机要是连着家长 WiFi，会断开一会儿', to ? [ '，稍后连回原来的 WiFi「', E('b', {}, to), '」' ] : '', '。' ]))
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
				tip([ '还剩 ', E('b', { 'class': 'dt-orange' }, Math.ceil(left / 60) + ' 分钟'), ' 自动关闭，没绑定时只开 30 分钟' ]),
				d.radioOff ? E('div', { 'style': 'margin-top:8px' }, [
					E('div', { 'class': 'dt-orange' }, '路由器的无线现在关着，家长 WiFi 发不出来，手机上搜不到'),
					E('button', { 'class': 'cbi-button cbi-button-action', 'style': 'margin-top:6px', 'click': ui.createHandlerFn(this, 'reopen') }, '打开无线并重新开放 30 分钟')
				]) : ''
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
				tip('· 点上方按钮再开 30 分钟；断电重开路由器也一样'),
				d.radioOff ? tip('· 路由器的无线现在关着：点上方按钮会把无线一起打开') : ''
			]);
		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, '还差一步：绑定到微信小程序'),
			E('div', { 'class': 'dt-ease' }, [
				E('div', {}, [ E('b', {}, '现在全部免费'), '：不用注册，不用绑卡，微信扫一下就能用。' ]),
				E('div', {}, [ E('b', {}, '为什么用小程序'), '：规则在手机上随时看、随时改，孩子要时间时你马上能收到；不在家也能管，家里人都能一起管。' ]),
				E('div', {}, [ E('b', {}, '不想用了'), '：在下面「高级管理 → 卸载程序」一键卸载，一点守护加的 WiFi 和网络设置都会还原。' ])
			]),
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
		if (this.byeWait) {
			if (!d && !this.byeDone) {
				this.byeDone = true;
				// LuCI 的菜单 / 特性缓存在 luci-session-store（sessionStorage 或 localStorage，随版本），
				// 只删这一个键，别的插件的键不动；登录态在 Cookie，不受影响
				try {
					[ localStorage, sessionStorage ].forEach(function(store) { store.removeItem('luci-session-store'); });
				} catch (e) {}
			}
			if (!this.byeDone && this.byeFailed(d)) { this.byeWait = 0; this.byeFail = d.jobs.uninstall; }
			else return this.byeView(!!this.byeDone);
		}
		if (this.byeFail) return this.byeFailView(d);
		if (!d)
			return E('div', { 'class': 'cbi-section' }, E('p', {}, '读不到一点守护的状态，请确认软件包已经装好。'));
		var wifi = d.parentWifi || '—';
		if (!d.parents && d.parentWifi) wifi += (d.claimLeft > 0 ? '（开放中，不用密码）' : '（已关闭，没绑定时只开 30 分钟）');
		return E('div', {}, [
			// root 临时密码放在最上面，进后台第一眼就能看到
			d.rootTemp ? E('div', { 'class': 'dt-warn' }, [
				E('div', { 'class': 'dt-warn-t' }, '关于 root 密码的安全设置'),
				E('div', {}, [ '为了便于接下来操作设备绑定，会临时无密码开放 30 分钟的「一点守护」家长 WiFi 热点。「一点守护」程序检测到当前 OpenWrt 系统为默认 root 空密码，为了防止他人连接热点后 SSH 访问管理端进行操作，无密码家长 WiFi 热点开放期间会临时把 root 密码设置为 ', E('b', { 'class': 'dt-red' }, d.rootTemp), '。30 分钟未完成绑定，家长 WiFi 热点会自动关闭，root 密码自动恢复默认空密码；完成设备绑定后，root 密码会自动同步设置为家长 WiFi 热点新密码，确保安全的同时也方便您统一登录管理。建议尽快按照如下步骤完成设备绑定，减少无密码家长 WiFi 热点开放时间，避免被他人连接蹭网。' ])
			]) : '',
			d.code ? this.bind(d) : '',
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '服务状态'),
				table([
					row('路由器编号', d.code || '—'),
					row('程序状态', good(d.running, '运行中', '没在运行')),
					row('家长 WiFi', wifi),
					row('主程序版本', d.version ? d.version + (d.released ? '（' + d.released + '）' : '') : '—'),
					row('绑定', d.parents ? good(true, '已绑定，' + d.parents + ' 位家人', '') : '还没绑定')
				])
			]),
			this.adv(d)
		]);
	},

	render: function(d) {
		var self = this;
		addCss();
		this.box = E('div', { 'class': 'dt' }, this.body(d));
		this.logoImg = E('img', { 'class': 'dt-logo', 'alt': '一点守护', 'src': L.resource('doti/logo-lockup.svg') });
		// 主题样式加载完才看得出明暗：页面挂上后判断一次，之后每次刷新再对一次（切换主题、跟随系统）；logo 明暗跟着换
		var theme = function() {
			self.box.classList.toggle('dt-dark', isDark());
			self.logoImg.src = L.resource('doti/logo-lockup' + (isDark() ? '-dark' : '') + '.svg');
		};
		this.theme = theme; this.last = d;
		this.fast();
		requestAnimationFrame(theme);
		// bootstrap 主题跟随系统时会改 <html data-darkmode>，跟着变
		if (window.MutationObserver) new MutationObserver(theme).observe(document.documentElement, { attributes: true, attributeFilter: [ 'data-darkmode' ] });
		// 30 秒刷新一次：剩余分钟、绑定好了以后换成已绑定的样子
		poll.add(function() { return self.refresh(); }, 30);
		return E('div', {}, [
			E('h2', {}, this.logoImg),
			E('div', { 'class': 'cbi-map-descr' }, '孩子上网时间管理：孩子网络用一会儿、慢一会儿，到点只限速不断网。上网规则、家人、上网记录都在微信小程序「一点守护」里管理。'),
			this.box
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
