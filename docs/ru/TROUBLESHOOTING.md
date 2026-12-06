[English](../en/TROUBLESHOOTING.md) | [Русский](TROUBLESHOOTING.md)

# Устранение неполадок

| Симптом | Причина | Решение |
|---|---|---|
| Состояние `auth_failed` (`E_AUTH`) | Неверный `vps_user` или пароль; повторы остановлены во избежание бана fail2ban | Проверьте пользователя и заново введите пароль в LuCI (**Настройки**) или `wrtgate passwd`, затем нажмите **Подключить** |
| Состояние `waiting` с `E_FORWARD` | Старая SSH-сессия на VPS ещё держит порт `8088` или `2222` | Настройте `ClientAliveInterval 30` и `ClientAliveCountMax 3` на VPS (`setup-vps.sh`); WrtGate переподключится автоматически после закрытия старого сокета |
| Состояние `proxy_unavailable` (`E_NOPROXY`) | `use_socks=1`, но порт `socks_host:socks_port` (например `127.0.0.1:1085`) не слушается | Запустите `sing-box` / `forkop` или отключите **Использовать локальный SOCKS5-прокси** |
| Состояние `hostkey_changed` (`E_HOSTKEY`) | Изменился ключ VPS при включённом `host_key_check=tofu` | Убедитесь, что VPS действительно переустанавливался, и нажмите **Сбросить ключ хоста** (`wrtgate reset-hostkey`) |
| IP забанен в `fail2ban` | Предыдущие частые попытки из `ssh.sh` или неверный пароль | Разбаньте IP: `fail2ban-client set sshd unbanip <IP>` или добавьте в `ignoreip` через `setup-vps.sh --fail2ban ignore=<IP>` |
| Нехватка места при установке | Переполнен `/overlay` (< 2 МБ свободно) | Удалите ненужные пакеты или используйте extroot |
| В LuCI не появилось меню **WrtGate** | Устаревший кеш LuCI или не перезагружен `rpcd` | Выполните `/etc/init.d/rpcd reload && rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/*` и обновите страницу |
| Проброшенные порты недоступны с ПК | Блокирует firewall VPS, Security Group облака, либо `GatewayPorts no` | Запустите `setup-vps.sh --status` на VPS, проверьте `ss -ltnp` и правила облачного провайдера |
