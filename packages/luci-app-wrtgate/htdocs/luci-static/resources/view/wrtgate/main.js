'use strict';
'require view';
'require form';
'require rpc';
'require uci';
'require poll';
'require ui';
'require wrtgate.i18n as i18n';

var callStatus = rpc.declare({
	object: 'wrtgate',
	method: 'status',
	expect: {}
});

var callGetLog = rpc.declare({
	object: 'wrtgate',
	method: 'get_log',
	params: ['lines'],
	expect: {}
});

var callClearLog = rpc.declare({
	object: 'wrtgate',
	method: 'clear_log',
	expect: {}
});

var callSetPassword = rpc.declare({
	object: 'wrtgate',
	method: 'set_password',
	params: ['password'],
	expect: {}
});

var callConnect = rpc.declare({
	object: 'wrtgate',
	method: 'connect',
	expect: {}
});

var callDisconnect = rpc.declare({
	object: 'wrtgate',
	method: 'disconnect',
	expect: {}
});

var callRestart = rpc.declare({
	object: 'wrtgate',
	method: 'restart',
	expect: {}
});

var callResetHostkey = rpc.declare({
	object: 'wrtgate',
	method: 'reset_hostkey',
	expect: {}
});

var CONNECTION_PROFILES = {
	mobile: {
		keepalive_interval: '15',
		keepalive_count: '5',
		connect_timeout: '30',
		backoff_min: '5',
		backoff_max: '60',
		stable_after: '60',
		ipqos_none: '1',
		tcp_keepalive: '0',
		tcp_mss: '1200',
		socks_fallback: '0'
	},
	standard: {
		keepalive_interval: '15',
		keepalive_count: '2',
		connect_timeout: '20',
		backoff_min: '15',
		backoff_max: '300',
		stable_after: '60',
		ipqos_none: '0',
		tcp_keepalive: '1',
		tcp_mss: '0',
		socks_fallback: '0'
	}
};

function formatDuration(sec, lang) {
	var s = parseInt(sec, 10) || 0;
	if (s < 0) s = 0;
	var d = Math.floor(s / 86400);
	var h = Math.floor((s % 86400) / 3600);
	var m = Math.floor((s % 3600) / 60);
	var ss = s % 60;
	var pad = function(n) { return n < 10 ? '0' + n : String(n); };
	var hms = pad(h) + ':' + pad(m) + ':' + pad(ss);
	return d > 0 ? (d + ' ' + i18n.t('unit.d', lang) + ' ' + hms) : hms;
}

function badgeStyle(state) {
	var bg = '#7f8c8d';
	if (state === 'connected')
		bg = '#27ae60';
	else if (state === 'connecting' || state === 'waiting' || state === 'proxy_unavailable')
		bg = '#d9822b';
	else if (state === 'auth_failed' || state === 'hostkey_changed')
		bg = '#c0392b';

	return 'display:inline-block;padding:3px 10px;border-radius:4px;color:#fff;font-weight:600;background:' + bg + ';';
}

function copyText(text, lang) {
	if (navigator.clipboard && navigator.clipboard.writeText) {
		navigator.clipboard.writeText(text).then(function() {
			ui.addNotification(null, E('p', i18n.t('msg.copied', lang)), 'info');
		});
		return;
	}
	var ta = document.createElement('textarea');
	ta.value = text;
	ta.style.position = 'fixed';
	ta.style.opacity = '0';
	document.body.appendChild(ta);
	ta.select();
	try { document.execCommand('copy'); } catch (e) {}
	document.body.removeChild(ta);
	ui.addNotification(null, E('p', i18n.t('msg.copied', lang)), 'info');
}

return view.extend({
	currentLang: 'en',
	pendingPassword: '',
	statusData: {},
	logVisible: false,
	pollRegistered: false,

	load: function() {
		return Promise.all([
			uci.load('wrtgate'),
			callStatus().catch(function() { return {}; })
		]);
	},

	t: function(key) {
		return i18n.t(key, this.currentLang);
	},

	renderStatusBody: function(st) {
		var self = this;
		var state = st.state || 'stopped';
		var configured = !!st.configured;
		var enabled = !!st.enabled;
		var err = st.error || '';
		var endpoints = st.endpoints || {};

		var rows = [
			[this.t('status.state'), E('span', { 'style': badgeStyle(state) }, this.t('state.' + state))],
			[this.t('status.transport'), st.transport === 'wss' ? this.t('transport.wss') : this.t('transport.ssh')],
			[this.t('status.uptime'), state === 'connected' ? formatDuration(st.uptime_s, this.currentLang) : '—'],
			[this.t('status.attempt'), String(st.attempt || 0)],
			[this.t('status.sessions'), String(st.sessions || 0)],
			[this.t('status.next_retry'), (state === 'waiting' && st.next_retry_in_s > 0) ? (st.next_retry_in_s + ' ' + this.t('unit.s')) : '—'],
			[this.t('status.last_error'), err ? (this.t('err.' + err) + ' (' + err + ')') : '—'],
			[this.t('status.version'), st.version || '—']
		];

		var tableRows = rows.map(function(r) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'style': 'width:32%;font-weight:600;' }, r[0]),
				E('td', { 'class': 'td left' }, r[1])
			]);
		});

		var missingDeps = Array.isArray(st.missing_deps) ? st.missing_deps : [];
		var depsNotice = missingDeps.length
			? E('div', { 'class': 'alert-message warning', 'style': 'margin-bottom:12px;' }, [
				E('strong', {}, this.t('msg.missing_deps') + missingDeps.join(', ') + '. '),
				E('span', {}, this.t('msg.missing_deps_hint'))
			])
			: E('span');

		var notice = !configured
			? E('div', { 'class': 'alert-message warning', 'style': 'margin-bottom:12px;' }, this.t('msg.not_configured'))
			: E('span');

		var btnConnect = E('button', {
			'class': 'cbi-button cbi-button-apply',
			'disabled': (!configured || (enabled && state !== 'auth_failed')) ? 'disabled' : null,
			'click': ui.createHandlerFn(this, function() {
				return callConnect().then(function() { return self.refreshStatus(); });
			})
		}, this.t('btn.connect'));

		var btnDisconnect = E('button', {
			'class': 'cbi-button cbi-button-reset',
			'disabled': !enabled ? 'disabled' : null,
			'click': ui.createHandlerFn(this, function() {
				return callDisconnect().then(function() { return self.refreshStatus(); });
			})
		}, this.t('btn.disconnect'));

		var btnRestart = E('button', {
			'class': 'cbi-button cbi-button-action',
			'disabled': !configured ? 'disabled' : null,
			'click': ui.createHandlerFn(this, function() {
				return callRestart().then(function() { return self.refreshStatus(); });
			})
		}, this.t('btn.restart'));

		var actions = [btnConnect, ' ', btnDisconnect, ' ', btnRestart];
		if (state === 'hostkey_changed') {
			actions.push(' ', E('button', {
				'class': 'cbi-button cbi-button-negative',
				'click': ui.createHandlerFn(this, function() {
					if (!window.confirm(self.t('msg.confirm_reset_hostkey')))
						return;
					return callResetHostkey().then(function() { return self.refreshStatus(); });
				})
			}, this.t('btn.reset_hostkey')));
		}

		var accessBlock = E('span');
		if (endpoints.luci || endpoints.ssh) {
			accessBlock = E('div', { 'style': 'margin-top:14px;padding:10px;border:1px solid #ddd;border-radius:4px;' }, [
				E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, this.t('status.access')),
				endpoints.luci ? E('div', { 'style': 'margin-bottom:4px;' }, [
					E('span', { 'style': 'margin-right:8px;' }, this.t('status.luci_url') + ':'),
					E('a', { 'href': endpoints.luci, 'target': '_blank', 'rel': 'noopener' }, endpoints.luci)
				]) : E('span'),
				endpoints.ssh ? E('div', {}, [
					E('span', { 'style': 'margin-right:8px;' }, this.t('status.ssh_cmd') + ':'),
					E('code', { 'style': 'margin-right:8px;' }, endpoints.ssh),
					E('button', {
						'class': 'cbi-button',
						'click': function(ev) {
							ev.preventDefault();
							copyText(endpoints.ssh, self.currentLang);
						}
					}, this.t('btn.copy'))
				]) : E('span')
			]);
		}

		return E('div', {}, [
			depsNotice,
			notice,
			E('table', { 'class': 'table' }, tableRows),
			E('div', { 'style': 'margin-top:12px;' }, actions),
			accessBlock
		]);
	},

	refreshStatus: function() {
		var self = this;
		var container = document.getElementById('wrtgate-status-box');
		if (!container) return Promise.resolve();
		return callStatus().then(function(st) {
			self.statusData = st || {};
			L.dom.content(container, self.renderStatusBody(self.statusData));
		}).catch(function() {});
	},

	refreshLog: function() {
		var self = this;
		var ta = document.getElementById('wrtgate-log-area');
		if (!ta) return Promise.resolve();
		return callGetLog(200).then(function(res) {
			var lines = (res && Array.isArray(res.lines)) ? res.lines : [];
			ta.value = lines.length ? lines.join('\n') : self.t('msg.log_empty');
			ta.scrollTop = ta.scrollHeight;
		}).catch(function() {});
	},

	render: function(results) {
		var self = this;
		this.statusData = (results && results[1]) || {};
		this.currentLang = i18n.resolveLang(uci.get('wrtgate', 'main', 'lang') || 'auto');

		var m = new form.Map('wrtgate', this.t('app.title'), this.t('app.subtitle'));
		var s = m.section(form.NamedSection, 'main', 'wrtgate');
		s.anonymous = true;
		s.addremove = false;

		s.tab('status', this.t('tab.status'));
		s.tab('settings', this.t('tab.settings'));
		s.tab('advanced', this.t('tab.advanced'));
		s.tab('log', this.t('tab.log'));

		// --- Tab 1: Status ---
		var oStatus = s.taboption('status', form.DummyValue, '_status_panel');
		oStatus.rawhtml = true;
		oStatus.cfgvalue = function() { return ''; };
		oStatus.renderWidget = function() {
			var box = E('div', { 'id': 'wrtgate-status-box' }, self.renderStatusBody(self.statusData));
			return box;
		};

		// --- Tab 2: Settings ---
		var o;
		o = s.taboption('settings', form.ListValue, 'transport', this.t('field.transport'), this.t('help.transport'));
		o.value('ssh', this.t('transport.ssh'));
		o.value('wss', this.t('transport.wss'));
		o.default = 'ssh';
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'ws_url', this.t('field.ws_url'), this.t('help.ws_url'));
		o.placeholder = 'wss://example.com:8443/wrtgate';
		o.depends('transport', 'wss');
		o.retain = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			if (!value)
				return true;
			return /^wss?:\/\/[A-Za-z0-9._:\[\]-]+(\/[^\s]*)?$/.test(value) ? true : self.t('err.E_CONFIG');
		};

		o = s.taboption('settings', form.Value, 'ws_sni', this.t('field.ws_sni'), this.t('help.ws_sni'));
		o.datatype = 'host';
		o.depends('transport', 'wss');
		o.retain = true;
		o.rmempty = true;

		o = s.taboption('settings', form.Flag, 'ws_insecure', this.t('field.ws_insecure'), this.t('help.ws_insecure'));
		o.default = '0';
		o.depends('transport', 'wss');
		o.retain = true;
		o.rmempty = false;

		o = s.taboption('settings', form.Flag, 'ws_fallback_ssh', this.t('field.ws_fallback_ssh'), this.t('help.ws_fallback_ssh'));
		o.default = '0';
		o.depends('transport', 'wss');
		o.retain = true;
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'vps_host', this.t('field.vps_host'), this.t('help.vps_host'));
		o.datatype = 'host';
		o.rmempty = true;

		o = s.taboption('settings', form.Value, 'vps_port', this.t('field.vps_port'), this.t('help.vps_port'));
		o.datatype = 'port';
		o.default = '22';
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'vps_user', this.t('field.vps_user'), this.t('help.vps_user'));
		o.default = 'root';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			return /^[a-z_][a-z0-9_-]{0,31}$/.test(value) ? true : self.t('err.E_CONFIG');
		};

		var missingDeps = Array.isArray(this.statusData.missing_deps) ? this.statusData.missing_deps : [];
		var passHelp = (this.statusData.has_password ? this.t('msg.password_set') : this.t('msg.password_unset')) + '. ' + this.t('help.password');
		if (missingDeps.indexOf('sshpass') !== -1)
			passHelp += ' [' + this.t('msg.missing_deps') + 'sshpass]';
		var oPass = s.taboption('settings', form.Value, '_password', this.t('field.password'), passHelp);
		oPass.password = true;
		oPass.rmempty = true;
		oPass.cfgvalue = function() { return ''; };
		oPass.write = function(section_id, value) {
			self.pendingPassword = value || '';
		};
		oPass.remove = function() {
			self.pendingPassword = '';
		};

		o = s.taboption('settings', form.Flag, 'use_socks', this.t('field.use_socks'), this.t('help.use_socks'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'socks_host', this.t('field.socks_host'), this.t('help.socks_host'));
		o.datatype = 'ip4addr';
		o.default = '127.0.0.1';
		o.depends('use_socks', '1');
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'socks_port', this.t('field.socks_port'), this.t('help.socks_port'));
		o.datatype = 'port';
		o.default = '1085';
		o.depends('use_socks', '1');
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'remote_luci_port', this.t('field.remote_luci_port'), this.t('help.remote_luci_port'));
		o.datatype = 'port';
		o.default = '8088';
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'remote_ssh_port', this.t('field.remote_ssh_port'), this.t('help.remote_ssh_port'));
		o.datatype = 'port';
		o.default = '2222';
		o.rmempty = false;

		var oProfile = s.taboption('settings', form.ListValue, 'profile', this.t('field.profile'), this.t('help.profile'));
		oProfile.value('mobile', this.t('profile.mobile'));
		oProfile.value('standard', this.t('profile.standard'));
		oProfile.value('custom', this.t('profile.custom'));
		oProfile.default = 'mobile';
		oProfile.rmempty = false;
		oProfile.onchange = function(ev, section_id, value) {
			var preset = CONNECTION_PROFILES[value];
			if (!preset || !self.map)
				return;
			Object.keys(preset).forEach(function(key) {
				var opts = self.map.lookupOption(key, section_id);
				if (opts && opts[0]) {
					var el = opts[0].getUIElement(section_id);
					if (el)
						el.setValue(preset[key]);
				}
			});
		};

		var markCustomProfile = function(ev, section_id) {
			if (!self.map)
				return;
			var opts = self.map.lookupOption('profile', section_id);
			if (opts && opts[0]) {
				var el = opts[0].getUIElement(section_id);
				if (el && el.getValue() !== 'custom')
					el.setValue('custom');
			}
		};

		var oLang = s.taboption('settings', form.ListValue, 'lang', this.t('field.lang'), this.t('help.lang'));
		oLang.value('auto', this.t('lang.auto'));
		oLang.value('en', this.t('lang.en'));
		oLang.value('ru', this.t('lang.ru'));
		oLang.default = 'auto';
		oLang.onchange = function(ev, section_id, value) {
			self.currentLang = i18n.resolveLang(value);
			uci.set('wrtgate', 'main', 'lang', value);
			return uci.save().then(function() {
				return self.load().then(function(res) {
					return self.render(res).then(function(node) {
						var mainEl = document.getElementById('maincontent');
						if (mainEl)
							L.dom.content(mainEl, node);
					});
				});
			});
		};

		// --- Tab 3: Advanced ---
		o = s.taboption('advanced', form.Value, 'local_luci_port', this.t('field.local_luci_port'), this.t('help.local_luci_port'));
		o.datatype = 'port';
		o.default = '80';

		o = s.taboption('advanced', form.Value, 'local_ssh_port', this.t('field.local_ssh_port'), this.t('help.local_ssh_port'));
		o.datatype = 'port';
		o.default = '22';

		o = s.taboption('advanced', form.Value, 'remote_bind', this.t('field.remote_bind'), this.t('help.remote_bind'));
		o.default = '0.0.0.0';

		o = s.taboption('advanced', form.ListValue, 'host_key_check', this.t('field.host_key_check'), this.t('help.host_key_check'));
		o.value('off', this.t('host_key.off'));
		o.value('tofu', this.t('host_key.tofu'));
		o.default = 'off';

		o = s.taboption('advanced', form.Value, 'keepalive_interval', this.t('field.keepalive_interval'), this.t('help.keepalive_interval'));
		o.datatype = 'range(5,300)';
		o.default = '15';
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Value, 'keepalive_count', this.t('field.keepalive_count'), this.t('help.keepalive_count'));
		o.datatype = 'range(1,20)';
		o.default = '5';
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Value, 'connect_timeout', this.t('field.connect_timeout'), this.t('help.connect_timeout'));
		o.datatype = 'range(5,120)';
		o.default = '30';
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Value, 'backoff_min', this.t('field.backoff_min'), this.t('help.backoff_min'));
		o.datatype = 'range(5,600)';
		o.default = '5';
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Value, 'backoff_max', this.t('field.backoff_max'), this.t('help.backoff_max'));
		o.datatype = 'range(15,3600)';
		o.default = '60';
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Value, 'stable_after', this.t('field.stable_after'), this.t('help.stable_after'));
		o.datatype = 'range(10,3600)';
		o.default = '60';
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Flag, 'ipqos_none', this.t('field.ipqos_none'), this.t('help.ipqos_none'));
		o.default = '1';
		o.rmempty = false;
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Flag, 'tcp_keepalive', this.t('field.tcp_keepalive'), this.t('help.tcp_keepalive'));
		o.default = '0';
		o.rmempty = false;
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Value, 'tcp_mss', this.t('field.tcp_mss'), this.t('help.tcp_mss'));
		o.default = '1200';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			if (!/^\d+$/.test(value))
				return self.t('err.E_CONFIG');
			var n = parseInt(value, 10);
			return (n === 0 || (n >= 536 && n <= 1460)) ? true : self.t('err.E_CONFIG');
		};
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Flag, 'socks_fallback', this.t('field.socks_fallback'), this.t('help.socks_fallback'));
		o.default = '0';
		o.rmempty = false;
		o.onchange = markCustomProfile;

		o = s.taboption('advanced', form.Value, 'bind_interface', this.t('field.bind_interface'), this.t('help.bind_interface'));
		o.rmempty = true;
		o.placeholder = 'wwan0';
		o.validate = function(section_id, value) {
			if (!value)
				return true;
			return /^[A-Za-z0-9][A-Za-z0-9_.:-]{0,14}$/.test(value) ? true : self.t('err.E_CONFIG');
		};

		o = s.taboption('advanced', form.Value, 'log_max_kb', this.t('field.log_max_kb'), this.t('help.log_max_kb'));
		o.datatype = 'range(16,1024)';
		o.default = '64';

		o = s.taboption('advanced', form.ListValue, 'log_level', this.t('field.log_level'), this.t('help.log_level'));
		o.value('error', 'error');
		o.value('warn', 'warn');
		o.value('info', 'info');
		o.value('debug', 'debug');
		o.default = 'info';

		o = s.taboption('advanced', form.Flag, 'log_syslog', this.t('field.log_syslog'), this.t('help.log_syslog'));
		o.default = '0';

		// --- Tab 4: Log ---
		var oLog = s.taboption('log', form.DummyValue, '_log_panel');
		oLog.rawhtml = true;
		oLog.cfgvalue = function() { return ''; };
		oLog.renderWidget = function() {
			var ta = E('textarea', {
				'id': 'wrtgate-log-area',
				'readonly': 'readonly',
				'style': 'width:100%;height:340px;font-family:monospace;font-size:12px;resize:vertical;box-sizing:border-box;'
			}, '');

			var btnRefresh = E('button', {
				'class': 'cbi-button',
				'click': ui.createHandlerFn(self, function() { return self.refreshLog(); })
			}, self.t('btn.refresh'));

			var btnClear = E('button', {
				'class': 'cbi-button cbi-button-reset',
				'click': ui.createHandlerFn(self, function() {
					if (!window.confirm(self.t('msg.confirm_clear_log')))
						return;
					return callClearLog().then(function() { return self.refreshLog(); });
				})
			}, self.t('btn.clear'));

			var btnDownload = E('button', {
				'class': 'cbi-button',
				'click': function(ev) {
					ev.preventDefault();
					var blob = new Blob([ta.value || ''], { type: 'text/plain;charset=utf-8' });
					var url = URL.createObjectURL(blob);
					var a = document.createElement('a');
					a.href = url;
					a.download = 'wrtgate.log';
					document.body.appendChild(a);
					a.click();
					document.body.removeChild(a);
					URL.revokeObjectURL(url);
				}
			}, self.t('btn.download'));

			setTimeout(function() { self.refreshLog(); }, 100);

			return E('div', {}, [
				E('div', { 'style': 'margin-bottom:8px;' }, [btnRefresh, ' ', btnClear, ' ', btnDownload]),
				ta
			]);
		};

		if (!this.pollRegistered) {
			this.pollRegistered = true;
			poll.add(function() {
				if (document.hidden)
					return;
				var ta = document.getElementById('wrtgate-log-area');
				var logTabVisible = !!(ta && ta.offsetParent !== null);
				var tasks = [self.refreshStatus()];
				if (logTabVisible)
					tasks.push(self.refreshLog());
				return Promise.all(tasks);
			}, 5);
		}

		this.map = m;
		return m.render();
	},

	handleSaveApply: function(ev) {
		var self = this;
		this.pendingPassword = '';
		return this.map.save(function() {
			return Promise.resolve();
		}).then(function() {
			return uci.changes();
		}).then(function(changes) {
			var hasChanges = changes && changes.wrtgate && Object.keys(changes.wrtgate).length > 0;
			if (!hasChanges)
				return;
			return uci.apply().catch(function(err) {
				var msg = (err && err.message) ? err.message : String(err || '');
				if (msg.indexOf('code 5') !== -1 || msg.indexOf('No data') !== -1)
					return;
				throw err;
			});
		}).then(function() {
			if (self.pendingPassword) {
				return callSetPassword(self.pendingPassword).then(function(res) {
					if (!res || res.ok === false) {
						var detail = (res && res.error) ? (': ' + res.error) : '';
						throw new Error(self.t('msg.password_save_failed') + detail);
					}
				});
			}
		}).then(function() {
			self.pendingPassword = '';
			ui.addNotification(null, E('p', self.t('msg.saved')), 'info');
			return self.refreshStatus();
		}).catch(function(err) {
			ui.addNotification(null, E('p', self.t('msg.save_error') + ': ' + (err && err.message ? err.message : err)), 'error');
		});
	}
});
