# Домашний сервер на ноутбуке (assistant-server)

Актуальный снимок конфигурации: 25.12.2026 (после завершения миграции и обновления колонки). Домашний сервер предназначен прежде всего для локальной серверной части голосового ассистента, разработки и экспериментов с распознаванием речи. Ниже зафиксирована итоговая конфигурация, а не история установки. Источники сведений — выводы команд, отчёты серверных агентов и проверки владельца. **Миграция завершена:** AI-ASSistant работает на домашней Ubuntu, Windows-клиенты и колонка переключены, выбранные внешние API используют выделенный SOCKS5-туннель, старый экземпляр выключен. VPS сохраняется как инфраструктурный узел для сертификата, туннеля и других проектов. Владелец подтвердил работу всего контура, включая сохранение громкости после перезагрузки колонки и отключение автоматического удаления истории голосовых команд. Там, где точное состояние не подтверждено выводом команды, это отмечено отдельно.

**Навигация для нового агента:** §1–5 — хост/ВМ, NAT, администрирование и питание; §6 — split DNS, HTTPS, сертификаты и API-туннель (в т. ч. §6.6 PermitOpen); §7–8 — замеры и диагностика; §9.1–3 — файлы, runtime и откат; §9.4–5 — внешние API и хранение истории; §9.6 — Mini 2 (сеть, NTP, патчи); §9.7 — дальнейшая работа. Не нужно перечитывать весь документ для локальной задачи.

## 1. Хост и виртуальная машина

| Параметр | Значение |
|---|---|
| Ноутбук | Acer Aspire A315-44P |
| CPU | AMD Ryzen 7 5700U, 8 ядер / 16 логических процессоров |
| RAM хоста | 16 ГБ физически (около 15,34 ГиБ доступно Windows) |
| ОС хоста | Windows 11 Pro, 10.0.26100 |
| Гипервизор | Штатный Microsoft Hyper-V, включён; служба vmms работает |
| Подключение хоста к сети | Wi-Fi, MediaTek Wi-Fi 6 MT7921; Ethernet не используется |
| Имя ВМ / hostname Linux | assistant-server |
| Гостевая ОС | Ubuntu Server 24.04 LTS (установочный образ 24.04.5 amd64) |
| Поколение ВМ | Generation 2, Secure Boot с шаблоном MicrosoftUEFICertificateAuthority |
| vCPU | 6 |
| RAM ВМ | 8 ГБ, статическая (Dynamic Memory отключена) |
| Диск ВМ | 80 ГБ, динамический VHDX, C:\Hyper-V\VMs\assistant-server\system.vhdx |
| Файловая система Linux | ext4, обычная разметка без LVM |
| Swap | 4 ГиБ |
| Пользователь Linux | dev (имеет sudo) |
| Автоматические контрольные точки | Отключены |

Фактические показания после базовой установки и обновлений: в Ubuntu около 7,8 ГиБ RAM, 524 МиБ used, 7,2 ГиБ available; корневая ФС /dev/sda2 — 78 ГБ, около 66 ГБ свободно; nproc = 6. Это исходная точка без развернутого ассистента, а не пределы под нагрузкой.

ВМ настроена на AutomaticStartAction=Start, AutomaticStartDelay=15 секунд, AutomaticStopAction=ShutDown. Проверено, что Ubuntu стартует вместе с Windows без входа пользователя. Окно VMConnect не обязано быть открыто: это только консоль. Открывать её на хосте при необходимости: `vmconnect.exe localhost assistant-server`.

## 2. Сеть и доступ

| Узел | Адрес / назначение |
|---|---|
| Домашняя сеть | 192.168.1.0/24, роутер Keenetic |
| Windows-хост | 192.168.1.44 |
| Роутер / DNS | 192.168.1.1 |
| Внутренний vSwitch | Assistant-NAT (Internal) |
| Имя и префикс WinNAT | Assistant-NAT, 192.168.250.0/24 |
| Виртуальный шлюз на Windows | 192.168.250.1/24, vEthernet (Assistant-NAT) |
| Ubuntu (eth0) | 192.168.250.10/24, статический |
| Default route Ubuntu | via 192.168.250.1 |
| DNS Ubuntu | 192.168.1.1 |
| SSH для устройств LAN | 192.168.1.44:2222 → 192.168.250.10:22/TCP |
| HTTPS для устройств LAN | 192.168.1.44:443 → 192.168.250.10:443/TCP |
| RDP Windows-хоста | 192.168.1.44:3389 (LAN) |
| Новый домен ассистента | assistant.makarov-b24.ru; в LAN → 192.168.1.44, публичный DNS → VPS |
| Внешний VPS | Старый сервер проекта ai.makarov-b24.ru; alias на ПК: ai-server-dev (проверять локальный SSH-конфиг) |

Схема: домашние устройства → Wi-Fi/Ethernet LAN → Windows-хост → внутренний Hyper-V switch + WinNAT → Ubuntu.

**Важные особенности:**

- ВМ не является отдельным устройством непосредственно в LAN; у неё собственная изолированная IPv4-подсеть. Не пытаться обращаться к 192.168.250.10 с основного ПК как к обычному LAN-адресу. С самого Windows-хоста прямой доступ к гостю работает.
- Внешний Hyper-V switch на Wi-Fi-адаптере MT7921 не используется: он нарушал интернет-соединение хоста. Оставить рабочую схему Internal + WinNAT. Штатный Default Switch сохранён, но для assistant-server не используется.
- Внутренний WinNAT не выдаёт гостю DHCP самостоятельно: статические параметры уже введены в установщике Ubuntu.
- SSH и HTTPS пробрасываются через Windows IP Helper (netsh interface portproxy). Фактические правила: listenaddress=0.0.0.0 listenport=2222 connectaddress=192.168.250.10 connectport=22 protocol=tcp; listenaddress=0.0.0.0 listenport=443 connectaddress=192.168.250.10 connectport=443 protocol=tcp. **Не заменять 0.0.0.0 на конкретный Wi-Fi IP:** слушатель с привязкой к 192.168.1.44 не поднимался после перезагрузки до получения адреса Wi-Fi. Wildcard-привязка исправила этот случай.
- Брандмауэр Windows: `Assistant SSH LAN` (TCP 2222) и `Assistant HTTPS LAN` (TCP 443) разрешают входящие соединения на локальный адрес 192.168.1.44 из подсети 192.168.1.0/24. Для HTTPS правило создано с Profile=Any, EdgeTraversalPolicy=Block; сохранено в PersistentStore. При создании новых правил для приложения сохранять ограничение LAN; wildcard-слушатель не означает разрешение доступа из интернета. Не создавать дополнительные широкие разрешающие правила.
- Portproxy поддерживает TCP, не UDP. При миграции приложения сначала установить реальные направления соединений и протоколы; пробрасывать только фактически нужные входящие TCP-порты. UDP, multicast и broadcast требуют отдельного решения. На роутере проброс в WAN не нужен и не предусмотрен этой схемой.
- IP Windows-хоста был стабильным на контрольных перезагрузках. Постоянную DHCP-резервацию 192.168.1.44 на Keenetic необходимо подтвердить, если это ещё не сделано.
- ICMP/ping хоста из LAN может блокироваться брандмауэром, даже когда SSH/RDP работают; проверять целевой TCP-порт.

В Ubuntu проверены: статический IP и маршрут, DNS, IPv4-доступ наружу (0% потерь в тестовом ping), HTTPS к GitHub (200), `sudo apt update` с архивом Ubuntu и security-репозиторием. IPv6 link-local у гостя есть, публичный IPv6 не настроен. HTTPS по новому домену с основного ПК проверен; локальный и публичный маршруты различаются (см. раздел 6).

## 3. Администрирование

**Основной ПК:**

SSH-конфиг (алиас уже работает):

```sshconfig
Host home
    HostName 192.168.1.44
    User dev
    Port 2222
```

Команда: `ssh home`. Публичный SSH-ключ добавлен для dev; пароль не нужно хранить в SSH-конфиге. Проверка неинтерактивного входа: `ssh -o BatchMode=yes home "whoami; hostname"`. Приватные ключи и пароли не переносить в репозиторий. Отключение парольного SSH-входа на госте отдельно не подтверждено; при необходимости сначала проверить вход по ключу, затем настроить.

RDP: `mstsc /v:192.168.1.44`. Удалённый рабочий стол на Windows 11 Pro включён, NLA сохранена. Правила RemoteDesktop-UserMode-In-TCP и RemoteDesktop-UserMode-In-UDP ограничены локальным адресом хоста и домашней подсетью. После перезагрузки Windows слушатель RDP успешно стартовал, доступ с основного ПК проверен. Windows Credential Guard на основном ПК намеренно оставлен включённым; он не разрешает использовать сохранённые RDP-учётные данные, поэтому пароль вводится вручную. Не отключать Defender/Credential Guard ради удобства. Графический рабочий стол в Ubuntu не установлен и не нужен.

**OpenCode:** подключение к home по SSH работает, агент выполняется под dev на assistant-server. Фактический основной каталог исходников после переноса: `/var/www/assistant.makarov-b24.ru/web/AI-ASSistant/`. Ранее в OpenCode был указан `/home/dev/projects/ai-assistant`; при следующем подключении выбрать фактический каталог, не создавать независимую вторую копию проекта. Изменение рабочего каталога в UI OpenCode отдельно не подтверждено. Не указывать домашний каталог целиком как рабочий проект. Другие проекты — отдельные подкаталоги /home/dev/projects.

**Sudo для агента:** предусмотрен вариант временной ручной авторизации через global timestamp, без передачи пароля в модель. Если установлен /etc/sudoers.d/90-dev-timestamp со строкой `Defaults:dev timestamp_type=global,timestamp_timeout=5`, то с основного ПК `ssh -t home "sudo -v"` авторизует sudo для сессий dev; `ssh home "sudo -K"` отзывает кэш. Вторая SSH-сессия: `ssh home "sudo -n id"` для проверки. Наличие/работу этого drop-in необходимо подтвердить перед использованием (не считать настройку проверенной только по плану). Таймаут 5 минут относится к неактивности, не к жёсткому сроку. Авторизация общая для процессов dev, отзыв не останавливает уже запущенные root-процессы. Не давать агенту пароль и не включать NOPASSWD:ALL без отдельного решения.

## 4. Питание, обновления, фоновая нагрузка Windows

В активной сбалансированной схеме питания **при питании от сети** настроено: закрытие крышки LIDACTION=0 (ничего не делать), таймер сна = 0, таймер гибернации = 0. Критически важно отличать настройки AC и DC. На батарее отдельные параметры; по последнему выводу таймер сна DC был 900 секунд. Работу по Wi-Fi с закрытой крышкой на зарядке проверили по SSH. Ноутбук поддерживает Modern Standby S0, не S3. Не использовать принудительное изменение режима сна через неподдерживаемые реестровые хаки.

Проверка/восстановление параметра крышки от сети:

```powershell
powercfg /qh SCHEME_CURRENT SUB_BUTTONS
powercfg /q SCHEME_CURRENT SUB_SLEEP
powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 0
powercfg /setactive SCHEME_CURRENT
```

При ошибках подключения после закрытия крышки проверять журнал System / Microsoft-Windows-Kernel-Power (506 — Modern Standby, 507 — выход), причину Lid и фактическую схему AC. До исправления LIDACTION закрытие крышки входило в S0 и приводило к Connection reset по SSH. Не диагностировать в таком случае исключительно NAT/SSH.

Политика Windows Update устанавливалась: HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU — NoAutoUpdate=0, AUOptions=2 (уведомлять, не устанавливать автоматически). Проверить действующие значения; устанавливать обновления и перезагружать хост вручную в согласованное время. Не отменяет уже ожидающих перезагрузки обновлений. Автозапуск ВМ не означает авто-восстановление хоста после длительного полного обесточивания; соответствующий BIOS/UEFI-параметр не проверен.

До включения Hyper-V после чистки автозагрузки чистая Windows в простое занимала около 4,02 ГБ (без открытых браузеров). Отключались автозапуск и фоновые функции браузеров, ненужные игровые и телефонные компоненты, службы неиспользуемых сторонних приложений (Saby, AnyDesk, RustDesk, WireGuard Manager и др.), часть утилит Acer. Не удалять системные компоненты и драйверы ради дальнейшей экономии памяти. Defender, Windows Search и используемый SearchHost WebView2 оставлены; сам Edge остаётся установленным и обновляемым, его StartupBoostEnabled и BackgroundModeEnabled запрещены. Службы Acer, связанные с питанием и аппаратными функциями, сохранены до уточнения их назначения. В HWiNFO при питании от сети наблюдались 79,5% заряда и 0 Вт зарядки, что согласуется с ограничением заряда до 80%; настройка Acer Care Center отдельно не подтверждена. Держать вентиляцию свободной. Результаты замеров мощности и температур см. в разделе 7.

## 5. Linux и общий AGENTS.md

Базовая установка: обновления Ubuntu, git, curl, wget, ca-certificates, unzip/zip, rsync, jq, htop, tmux, ripgrep, tree, ncdu, build-essential, Python 3/pip/venv, ffmpeg, sqlite3. Проверка отдельных версий при необходимости. Проектные зависимости не смешивать с базовой ОС; Python-зависимости проекта устанавливать в venv по его requirements/lockfile.

Источник общих правил: `jon4eg04/usefull`, ветка main, `codex-bootstrap/AGENTS.md`. На сервере:
- канонический файл: `/etc/codex/AGENTS.md`;
- ссылка для OpenCode: `/home/dev/.config/opencode/AGENTS.md` → `/etc/codex/AGENTS.md`;
- скрипт синхронизации: `/usr/local/sbin/codex-agents-sync`;
- расписание: `/etc/cron.d/codex-agents-sync` (каждые 15 минут, root).
  
OpenCode-агент подтвердил hostname assistant-server, пользователя dev и путь глобальных правил /etc/codex/AGENTS.md. Синхронизацию по расписанию отдельно проверить: `systemctl is-active cron`; `cat /etc/cron.d/codex-agents-sync`; `sudo /usr/local/sbin/codex-agents-sync`. Не дублировать глобальный файл в каждом проекте. Superpowers отдельно в OpenCode не настраивался, наличие не предполагать; общий AGENTS.md пока ссылается на него.

## 6. Локальный домен, HTTPS и инфраструктура сертификатов

### 6.1. Архитектура и DNS

Действующий домен нового сервера: `assistant.makarov-b24.ru`. Приложение уже подключено с прежним префиксом URL `/AI-ASSistant/...`; старый домен `ai.makarov-b24.ru` и другие проекты на VPS не менялись.

Домен зарегистрирован в REG.RU; авторитетные DNS — ns1.reg.ru и ns2.reg.ru. Публичная A-запись `assistant` в зоне makarov-b24.ru указывает на публичный IPv4 существующего VPS, а не на домашний адрес. Создавать публичный проброс на домашний сервер не нужно. Доступ API REG.RU не включали для этой задачи: от первоначальной схемы DNS-01 отказались, чтобы не выдавать постоянный доступ к DNS всего аккаунта.

У одного имени две точки назначения (split DNS):

| Откуда выполняется запрос | Результат DNS | Назначение |
|---|---|---|
| Домашняя сеть с DNS Keenetic | 192.168.1.44 | Windows → TCP 443 portproxy → Ubuntu 192.168.250.10:443 |
| Публичный DNS | Публичный IPv4 VPS (см. A-запись) | Apache VPS; HTTP-01 для ACME, HTTPS и прочие HTTP-пути возвращают 404 |

Keenetic Speedster KN-3013: статическая запись добавляется через Web CLI (http://192.168.1.1/a, вкладка Parse) или CLI:

```text
ip host assistant.makarov-b24.ru 192.168.1.44
system configuration save
```

Эффективный локальный маршрут до домашней Ubuntu подтверждён владельцем через HTTPS /healthz с ПК. Отдельный вывод команды роутера и подтверждение постоянной DHCP-резервации адреса хоста в этом снимке отсутствуют. Не менять глобальные DNS-параметры, если уже работает локальная запись.

Устройства должны использовать DNS Keenetic либо эквивалентное разрешение локального имени. При DoH, внешнем DNS, корпоративном VPN или прокси браузер/клиент может получить публичный адрес и попасть на VPS (404). Для локального домена настроить исключение из удалённого проксирования; проверять DNS и конечный ответ, а не только доверие TLS. Публичный и локальный Apache используют один и тот же сертификат.

Проверка с основного ПК (PowerShell):

```powershell
ipconfig /flushdns
Resolve-DnsName assistant.makarov-b24.ru -Type A -Server 192.168.1.1
Resolve-DnsName assistant.makarov-b24.ru -Type A
curl.exe --noproxy "*" https://assistant.makarov-b24.ru/healthz
```

Ожидается 192.168.1.44 и тело `assistant-server-local-ok` без отключения проверки TLS. Для изолированной проверки Windows portproxy и Apache, исключив DNS:

```powershell
curl.exe --noproxy "*" --resolve assistant.makarov-b24.ru:443:192.168.1.44 https://assistant.makarov-b24.ru/healthz
```

Публичное разрешение проверять отдельно, например с VPS или через внешний резолвер. Прямой запрос к ns1.reg.ru с ПК однажды вернул RCODE_REFUSED; обычный рекурсивный DNS затем успешно вернул A-запись. Не пересоздавать запись из-за одного такого отказа.

### 6.2. Windows TCP 443 (проверено)

Добавлен второй portproxy через IP Helper (существующий SSH не изменён). Команды ниже нужны для восстановления при утрате конфигурации, не для повторного создания уже существующих правил. Перед восстановлением проверить, свободен ли порт и нет ли правила с тем же именем.

```powershell
netsh interface portproxy add v4tov4 listenaddress=0.0.0.0 listenport=443 connectaddress=192.168.250.10 connectport=443
New-NetFirewallRule -DisplayName "Assistant HTTPS LAN" -Direction Inbound -Action Allow -Protocol TCP -LocalPort 443 -LocalAddress 192.168.1.44 -RemoteAddress 192.168.1.0/24 -Profile Any
```

443 — только LAN и явно разрешённое направление из отдельного сегмента колонки (§9.6). На Keenetic WAN port forwarding не требуется. Порт 80 Windows в рамках этой схемы не пробрасывали. Ubuntu Apache видит соединения через Windows portproxy; не предполагать сохранение реального IP клиента в логах Apache и не заменять аутентификацию фильтрацией по IP.

### 6.3. VPS: публичный технический Apache и Let's Encrypt

Сертификат выпускается и продлевается на действующем публичном VPS средствами Certbot/HTTP-01 (webroot). VPS не проксирует входящий трафик на домашний сервер. Для восстановления VPS использовать его действующий SSH-конфиг или публичный DNS; не использовать новый домен без проверки резолвера из LAN. Домашняя система синхронизации использует непосредственно зафиксированный публичный IP VPS.

| Компонент на VPS | Путь / состояние |
|---|---|
| Apache HTTP vhost (80/TCP) | /etc/apache2/sites-available/assistant.makarov-b24.ru.conf, enabled |
| Пустой DocumentRoot | /var/www/assistant.makarov-b24.ru |
| Webroot для HTTP-01 | /var/www/assistant.makarov-b24.ru-acme |
| Реальный путь challenge | /var/www/assistant.makarov-b24.ru-acme/.well-known/acme-challenge/ (Apache Alias) |
| Apache HTTPS vhost (443/TCP) | /etc/apache2/sites-available/assistant.makarov-b24.ru-tls-placeholder.conf, enabled; несмотря на имя файла, здесь уже настоящий сертификат Let's Encrypt, не snakeoil |
| Certbot renewal config | /etc/letsencrypt/renewal/assistant.makarov-b24.ru.conf (authenticator=webroot) |
| Certbot timer | certbot.timer, enabled/active |
| Оригинал цепочки | /etc/letsencrypt/live/assistant.makarov-b24.ru/fullchain.pem |
| Оригинал ключа | /etc/letsencrypt/live/assistant.makarov-b24.ru/privkey.pem (архивный ключ 0600 root:root) |
| Дополнительные PEM | cert.pem, chain.pem в том же live-каталоге |

HTTP: 200 только для существующего challenge-файла, 404 для корня, самого каталога challenge и остальных URL. HTTPS: валидный TLS, 404 на всех путях. Проксирования на дом нет. Не отключать этот vhost или публичную A-запись после миграции: они нужны для продления сертификата; не менять чужие vhost. Старый сайт ai.makarov-b24.ru после установки проверен: HTTP 301, HTTPS 200 с прежним доверенным сертификатом.

Сертификат содержит единственное DNS-имя в SAN: assistant.makarov-b24.ru. На момент снимка первый выпуск: 2026-12-24 23:48:42 UTC — 2027-03-24 23:48:41 UTC. Даты будут меняться при продлении; текущие проверять через openssl/certbot. `certbot renew --dry-run --cert-name assistant.makarov-b24.ru` уже прошёл с exit 0. Реальное автоматическое продление в будущем ещё не наблюдалось.

Диагностика на VPS (с sudo/root):

```bash
sudo apache2ctl configtest
sudo apache2ctl -S
sudo certbot certificates
systemctl status certbot.timer --no-pager
sudo certbot renew --dry-run --cert-name assistant.makarov-b24.ru
curl -sS --resolve assistant.makarov-b24.ru:443:127.0.0.1 -o /dev/null -w '%{http_code}\n' https://assistant.makarov-b24.ru/
```

В последней команде ожидаемый 404 — норма; ошибки проверки TLS не должны игнорироваться. Не применять глобальное принудительное продление всех сертификатов, если диагностируется только данный домен.

### 6.4. VPS: ограниченный экспорт сертификата через SSH

Цепочка доставки: Certbot → deploy hook → атомарно опубликованный архив → SSH с принудительной командой → домашний root-сервис. Публичный SSH-порт VPS — TCP 22; отдельный публичный порт/HTTP endpoint для выгрузки ключа не создавался.

| Объект | Путь / свойства |
|---|---|
| Системный пользователь | assistant-cert-export; пароль заблокирован, только собственная группа, без sudo; shell /bin/sh используется для запуска forced command |
| Home / SSH dir | /home/assistant-cert-export и /home/assistant-cert-export/.ssh, 0750 root:assistant-cert-export |
| Разрешённый SSH-ключ | /home/assistant-cert-export/.ssh/authorized_keys, 0640 root:assistant-cert-export |
| Хранилище | /var/lib/assistant-cert-export, 0750 root:assistant-cert-export |
| Архив | /var/lib/assistant-cert-export/assistant-cert.tar.gz, 0640 root:assistant-cert-export |
| Исполняемый каталог | /usr/local/libexec/assistant-cert-export, 0755 root:root |
| Forced command | /usr/local/libexec/assistant-cert-export/export-archive, 0755 root:root |
| Deploy hook | /etc/letsencrypt/renewal-hooks/deploy/assistant-cert-export, 0755 root:root |

В authorized_keys указан единственный специальный публичный Ed25519-ключ (его приватная пара находится только у root домашней Ubuntu). Ограничения: restrict, no-port-forwarding, no-agent-forwarding, no-X11-forwarding, no-pty, command с указанным выше export-archive. Не заменять на обычный SSH-доступ, не добавлять пользователя в sudo, не включать пароль, shell или forwarding ради удобства. Глобальный sshd_config не изменялся.

Получение архива — SSH без удалённой команды, forced command возвращает tar.gz в stdout. Любые пользовательские команды отклоняются. Архив содержит строго два обычных файла без ссылок/прочих записей: fullchain.pem и privkey.pem. Пользователь читает, но не может менять хранилище и исходные файлы Certbot. Deploy hook проверяет RENEWED_LINEAGE на точное совпадение /etc/letsencrypt/live/assistant.makarov-b24.ru, проверяет пару ключ/сертификат и атомарно обновляет архив через временный файл, flock и mv; не выполняет экспорт чужих сертификатов. Первый архив уже опубликован.

На VPS тестовый отдельный sshd на loopback подтвердил экспорт, отказ произвольной команды и запрет forwarding; после теста он удалён. Реальное получение архива домашней машиной с её выделенным ключом тоже прошло успешно. sshd -t = OK.

Восстановление/диагностика:

```bash
sudo sshd -t
sudo ls -ld /var/lib/assistant-cert-export /home/assistant-cert-export/.ssh
sudo stat -c '%a %U:%G %n' /var/lib/assistant-cert-export/assistant-cert.tar.gz
sudo tar -tzf /var/lib/assistant-cert-export/assistant-cert.tar.gz
sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

Не выводить архив/privkey.pem на экран, в чат или логи. Не ослаблять права исходных файлов Let's Encrypt. Для диагностики экспорта достаточно списка имён файлов, метаданных или проверки сертификата по открытой части.

### 6.5. Домашняя Ubuntu: получение, установка и автоматическое обновление сертификата

Apache 2.4.58 (штатные репозитории Ubuntu), служба apache2 enabled/active. Модули ssl/rewrite включены. Установлен штатный PHP 8.3.6 и mod_php, MPM переключён на prefork; все тесты совместимости прошли. Системное Python-окружение не изменяли через --break-system-packages.

| Объект | Путь / состояние |
|---|---|
| Скрипт получения и установки | /usr/local/sbin/assistant-cert-sync |
| Каталог для SSH-атрибутов | /etc/assistant-cert-sync, 0700 root:root |
| Выделенный приватный SSH-ключ | /etc/assistant-cert-sync/id_ed25519, 0600 root:root |
| Публичный ключ для VPS | /etc/assistant-cert-sync/id_ed25519.pub, 0644 root:root |
| Закреплённый host key VPS | /etc/assistant-cert-sync/known_hosts |
| Системный каталог сертификатов | /etc/ssl/assistant.makarov-b24.ru, root:root, 0700 |
| Релизы сертификатов | /etc/ssl/assistant.makarov-b24.ru/releases/ (отдельный каталог на релиз) |
| Текущий релиз | /etc/ssl/assistant.makarov-b24.ru/current (symlink) |
| Пути, используемые Apache | /etc/ssl/assistant.makarov-b24.ru/current/fullchain.pem и current/privkey.pem |
| systemd service | /etc/systemd/system/assistant-cert-sync.service |
| systemd timer | /etc/systemd/system/assistant-cert-sync.timer, enabled/active |
| Apache HTTPS vhost | /etc/apache2/sites-available/assistant.makarov-b24.ru.conf, enabled |
| Тестовый endpoint | /healthz; /var/www/assistant-health/healthz.txt |

Соединение с VPS по его публичному IPv4 (зашит в скрипте), TCP 22, пользователь assistant-cert-export, строгая проверка host key (StrictHostKeyChecking=yes). **Не использовать assistant.makarov-b24.ru как адрес SSH с домашнего сервера:** локальный DNS вернёт IP ноутбука, а не VPS. Проверенный Ed25519 fingerprint VPS: SHA256:WHeUW9Q19Ad046YhT9xhiBdCbUZkpHfbNzcat9sxCtc. Это публичный отпечаток, не секрет; при смене VPS/host key проверить новый ключ через доверенную административную сессию, не отключать проверку. Не использовать основной SSH-ключ владельца или агента.

Скрипт проверяет архив до распаковки, допустимые имена и типы файлов, домен, срок действия, доверенную цепочку и соответствие ключа. PEM-файлы устанавливаются в версионный релиз (privkey.pem 0600, fullchain.pem 0644, root:root; родительские каталоги закрыты). Переключение current атомарное; при ошибке проверки конфигурации/reload Apache возвращается предыдущая ссылка. Битый конфиг/откат протестированы; рабочий конфиг восстановлен, Syntax OK. При неизменном сертификате файлы не переписываются и Apache не перезагружается.

Таймер запускается через ~2 минуты после загрузки и ежедневно. При временной недоступности VPS скрипт делает 3 SSH-попытки с паузой 5 секунд; service имеет Restart=on-failure, задержка 30 секунд. Проверять актуальное расписание командой list-timers, фиксированное время следующего запуска не является настройкой. Утрата связи с VPS не должна мешать работе уже установленного действительного сертификата и локальных сервисов; контролировать срок действия при длительной недоступности. Не удалять старый рабочий релиз и не заменять TLS вручную без учёта механизма синхронизации.

```bash
sudo systemctl status apache2 assistant-cert-sync.timer
systemctl list-timers assistant-cert-sync.timer --no-pager
journalctl -u assistant-cert-sync.service -n 50 --no-pager
sudo readlink -f /etc/ssl/assistant.makarov-b24.ru/current
sudo openssl x509 -in /etc/ssl/assistant.makarov-b24.ru/current/fullchain.pem -noout -subject -issuer -dates
sudo apache2ctl configtest
curl -fsS --resolve assistant.makarov-b24.ru:443:127.0.0.1 https://assistant.makarov-b24.ru/healthz
sudo /usr/local/sbin/assistant-cert-sync
```

Сейчас /healthz возвращает assistant-server-local-ok; домашний DocumentRoot уже переключён на /var/www/assistant.makarov-b24.ru, маршруты /AI-ASSistant/... подключены. Внешний VPS по-прежнему отдаёт 404. Сохранить текущий TLS/vhost и простой диагностический endpoint при дальнейших доработках. Не переносить сюда сертификат старого домена ai.makarov-b24.ru. TLS валидирован на Ubuntu с системным trust store и на основном ПК через локальный HTTPS-маршрут. Внешний VPS проверен на 404 и валидный TLS; доступ к **домашнему приложению** извне не предусмотрен. Следующее реальное автоматическое обновление сертификата (renewal + export + pull) ещё не наблюдалось, но отдельные звенья, dry-run, получение и повторная синхронизация проверены.

### 6.6. Выборочный исходящий SOCKS5 через VPS (работающий транспорт приложения)

Прямые DNS/TCP/TLS к внешним API работали, но функциональный доступ оказался ограничен: OpenAI возвращал 403 unsupported_country_region_territory, OpenRouter — 403 Access denied by security policy (точная причина отказа не установлена), Spotify Web API с действующим токеном на /v1/me и /v1/search — 403 Spotify is unavailable in this country. Первые проверки /me/player/devices и /me/player не доказывали доступность всего Spotify API. Поэтому выделенный SSH-туннель используется для серверных запросов OpenAI и Spotify; OpenRouter разрешён для диагностики и будущей интеграции. Не путать его с независимым SSH-экспортом сертификатов (разные аккаунты и ключи).

Важно: сетевой маршрут сам по себе не подтверждает право доступа к сервисам из выбранной страны или соблюдение условий провайдера; проверять применимые требования перед эксплуатацией. Активные HTTP-клиенты приложения подключены к прокси выборочно. Общесистемные proxy-переменные не заданы.

**Домашняя Ubuntu (assistant-server):**

| Объект | Путь / состояние |
|---|---|
| SOCKS5 | 127.0.0.1:1080; только IPv4 loopback, не LAN и не WAN |
| Служба systemd | /etc/systemd/system/assistant-api-proxy.service (0644 root:root), active/enabled |
| Пользователь службы | assistant-api-proxy, непривилегированный, shell /usr/sbin/nologin |
| Home | /var/lib/assistant-api-proxy, 0700 |
| Выделенный SSH-ключ | /var/lib/assistant-api-proxy/.ssh/id_ed25519, 0600, принадлежит пользователю службы |
| Публичный ключ | /var/lib/assistant-api-proxy/.ssh/id_ed25519.pub, 0644 |
| Закреплённый ключ VPS | /var/lib/assistant-api-proxy/.ssh/known_hosts, 0600; fingerprint совпадает с cert-sync |

Служба запускает ssh -N -D 127.0.0.1:1080 на публичный IPv4 VPS (см. ExecStart unit), TCP 22, пользователь assistant-api-proxy, со своим IdentityFile и known_hosts, StrictHostKeyChecking=yes, BatchMode=yes, IdentitiesOnly=yes, PasswordAuthentication=no, KbdInteractiveAuthentication=no, ExitOnForwardFailure=yes, ConnectTimeout=15, ServerAliveInterval=30, ServerAliveCountMax=3. Служба User/Group=assistant-api-proxy, NoNewPrivileges=yes, UMask=0077; After/Wants=network-online.target, Restart=always, RestartSec=10s, StartLimitIntervalSec=0. Включена в multi-user.target. Не использовать локально разрешаемый assistant.makarov-b24.ru для SSH к VPS.

**VPS:**

| Объект | Путь / состояние |
|---|---|
| Пользователь туннеля | assistant-api-proxy, системный, без дополнительных групп/sudo, home /nonexistent, shell /usr/sbin/nologin |
| SSH drop-in | /etc/ssh/sshd_config.d/60-assistant-api-proxy.conf, 0644 root:root |
| AuthorizedKeysFile | /etc/ssh/authorized_keys/assistant-api-proxy, **0640 root:assistant-api-proxy** (не 0600 root:root) |
| Разрешённые TCP endpoints (PermitOpen) | api.openai.com:443, openrouter.ai:443, api.spotify.com:443, accounts.spotify.com:443 |

Match User ограничивает только данного пользователя: AuthenticationMethods publickey, AllowTcpForwarding local, PermitOpen (четыре адреса выше), PermitListen none, GatewayPorts no, AllowAgentForwarding no, X11Forwarding no, PermitTTY no, PermitTunnel no, MaxSessions 0. Дополнительные ограничения в authorized_keys. SSH shell/exec/subsystems недоступны; не добавлять пользователя в sudo, не включать пароль и не снимать ограничения. Не открывать новый порт на VPS: SOCKS создаётся штатным SSH на домашней стороне.

Важный нюанс восстановления: OpenSSH читает authorized_keys с правами целевой учётной записи, поэтому файл, принадлежащий root:root с 0600, не подходит. Права исправлены на root:assistant-api-proxy 0640, подтверждено чтение и невозможность записи пользователем. При восстановлении проверить traversal родительских каталогов, не отключать StrictModes. Основной SSH на VPS слушает 22, настройки dev и certificate-export не изменялись. sshd -t и эффективные параметры sshd -T -C проверялись перед reload; живое подключение из Ubuntu подтвердило рабочую аутентификацию.

**Результаты транспортных проверок (из домашней Ubuntu):**

| Проверка | HTTP / результат | Примерная задержка |
|---|---|---:|
| OpenAI /v1/models напрямую | 403, unsupported_country_region_territory | 114–178 мс |
| OpenRouter /api/v1/key напрямую | 403, security policy | 100–118 мс |
| OpenAI /v1/models через SOCKS5h, без ключа | 401 | 357 мс |
| OpenAI /v1/models через SOCKS5h, с текущим ключом | 200, 95 моделей | 993 мс |
| OpenRouter /api/v1/key через SOCKS5h, без ключа | 401 | 278 мс |
| OpenRouter /api/v1/key через SOCKS5h, с текущим ключом | 200 | 391 мс |
| Spotify /v1/me/player/devices напрямую, без ключа | 401 (не подтверждает работу с токеном) | 139 мс |
| Spotify /v1/me и /v1/search напрямую, с токеном | 403, региональное ограничение | 145–172 мс |
| Spotify через SOCKS5h после расширения PermitOpen | Работа приложения подтверждена владельцем | отдельно не измерялась |

Перезапуск assistant-api-proxy.service проверен: новый PID, порт loopback и SSH-соединение восстановились, повторный авторизованный GET OpenAI вернул 200. Эти тесты OpenAI/OpenRouter были бесплатными диагностическими GET. После расширения allowlist владелец сверил эффективный PermitOpen на VPS и подтвердил работу ассистента со Spotify. /healthz, TLS и assistant-cert-sync проверены независимо от туннеля.

Диагностика дома (без секретов):

```bash
systemctl status assistant-api-proxy.service --no-pager
journalctl -u assistant-api-proxy.service -n 50 --no-pager
sudo ss -ltnp | grep ':1080'
curl -sS --max-time 15 --proxy socks5h://127.0.0.1:1080 --noproxy "" -o /dev/null -w '%{http_code}\n' https://api.openai.com/v1/models
curl -sS --max-time 15 --proxy socks5h://127.0.0.1:1080 --noproxy "" -o /dev/null -w '%{http_code}\n' https://openrouter.ai/api/v1/key
curl -sS --max-time 15 --proxy socks5h://127.0.0.1:1080 --noproxy "" -o /dev/null -w '%{http_code}\n' https://api.spotify.com/v1/me/player/devices
curl -sS --max-time 15 --proxy socks5h://127.0.0.1:1080 --noproxy "" -o /dev/null -w '%{http_code}\n' https://accounts.spotify.com/api/token
```

Без ключа ожидается HTTP 401 для OpenAI, OpenRouter и Spotify Web API; GET на Spotify /api/token обычно возвращает 405. Ответ HTTP подтверждает доступность направления, а не права ключа или OAuth. Указанные проверки не делают запросы к моделям. SOCKS5h означает разрешение DNS на удалённой стороне. Запрос к неразрешённому имени через туннель должен завершаться ошибкой. Для будущих провайдеров расширять только точечный PermitOpen/ограничения ключа с проверкой эффективной конфигурации и отрицательными тестами; не делать публичный SOCKS-порт или всеобщий выход в интернет.

Диагностика VPS:

```bash
sudo sshd -t
sudo sshd -T -C user=assistant-api-proxy,host=localhost,addr=127.0.0.1 | grep -E 'allowtcpforwarding|permitopen|permitlisten|maxsessions|authenticationmethods|authorizedkeysfile'
sudo -u assistant-api-proxy test -r /etc/ssh/authorized_keys/assistant-api-proxy && echo READ_OK
sudo -u assistant-api-proxy test ! -w /etc/ssh/authorized_keys/assistant-api-proxy && echo NOT_WRITABLE
```

Маршрутизация приложения: конфигурация `config/api-proxy.json` в корне проекта — единое место с `proxy_url=socks5h://127.0.0.1:1080` и разрешёнными провайдерами/хостами. PHP-помощник `spotify/src/api-proxy.php` (`apiProxyForUrl()`) и Python `preview/transcribe.py` (`api_proxy_for_url()`, `requests.Session` с `trust_env=False`) проверяют список хостов; запрещён неявный прямой fallback при отказе. OpenAI Responses/audio, Spotify Web API и OAuth token/refresh должны пользоваться прокси (конкретные HTTP-клиенты см. §9.4). OpenRouter разрешён, но активного клиента пока нет. Изменение VPS PermitOpen отдельно от изменения allowlist приложения; новые направления проверять на обоих уровнях. Локальные устройства, браузерный OAuth /authorize (переход браузера), SSH, TLS для своего домена и сертификатная синхронизация не маршрутизируются этим туннелем. Не добавлять браузерные CDN/обложки и произвольные домены в PermitOpen.

## 7. Энергопотребление, производительность и охлаждение

Замеры HWiNFO на Windows при работающей ВМ; CPU-нагрузка создавалась из Ubuntu командой `stress-ng --cpu 6 --cpu-method matrixprod --timeout 5m --metrics-brief`. Проверяется нагрузка на выделенные ВМ 6 vCPU, не абсолютный максимум ноутбука. stress-ng установлен; все три пятиминутных прогона завершились без ошибок.

| Режим | Средняя / пиковая мощность ЦП (Вт) | Средняя / пиковая температура (°C) | Bogo ops/s |
|---|---:|---:|---:|
| Простой, батарея | 1,29 / 2,54 | 37,4 / 43,6 | — |
| Стресс, батарея | 11,19 / 14,69 | 71,3 / 78,5 | 4024,91 |
| Стресс, сеть, закрытая крышка | 21,60 / 29,78 | 90,8 / 92,5 | 6009,44 |
| Стресс, сеть, открытая крышка | 18,44 / 29,82 | 89,9 / 92,5 | 5810,67 |

Мощность всего ноутбука по скорости разряда батареи: простой 4,39 Вт в среднем / 5,65 Вт пик; стресс 18,27 Вт в среднем / 21,74 Вт пик. Интервалы HWiNFO отличаются (часть захватывает время после нагрузки), поэтому средние сравнивать приблизительно. Из сети производительность в тесте выше примерно на 49%; признаков существенного выигрыша от открытой крышки по одному прогону нет. От сети достигаются показания Thermal Limit 100% и PPT Fast Limit 100%; точная причина/механизм ограничений не установлены. Лимиты CPU не менялись. Не делать вывод о температуре реального STT по стресс-тесту; повторить замеры после запуска ассистента, обеспечить свободные вентиляционные отверстия, наблюдать за длительной температурой.

Расчёт затрат, не прямой замер розетки: при оценочных 6 Вт в течение 23 ч/сутки и 35 Вт в течение 1 ч/сутки — 5,19 кВт·ч за 30 суток, около 39 руб./месяц при тарифе 7,54 руб./кВт·ч. Мощность от розетки и абсолютный пик не измерялись ваттметром; не считать эту оценку результатом прямого измерения.

## 8. Быстрая диагностика

Windows-хост (PowerShell от администратора):

```powershell
Get-VM -Name "assistant-server" | Select Name,State,Uptime,AutomaticStartAction,AutomaticStartDelay,AutomaticStopAction
Get-VMSwitch
Get-NetNat
Get-NetIPConfiguration -InterfaceAlias "Беспроводная сеть"
netsh interface portproxy show all
Get-NetTCPConnection -LocalPort 2222,3389,443 -State Listen -ErrorAction SilentlyContinue
Test-NetConnection 192.168.250.10 -Port 22
Test-NetConnection 192.168.250.10 -Port 443
Get-Service vmms,iphlpsvc,TermService
Get-NetFirewallRule -DisplayName 'Assistant HTTPS LAN'
```

В Ubuntu:

```bash
hostname; whoami
ip -br addr
ip route
resolvectl dns
systemctl is-active ssh apache2 assistant-cert-sync.timer assistant-api-proxy.service
systemctl --user status ai-assistant-preview-voice.service --no-pager
free -h
df -h /
nproc
```

С основного ПК: `ssh -o ConnectTimeout=5 home "hostname; uptime"`; `Test-NetConnection 192.168.1.44 -Port 3389`; `curl.exe --noproxy "*" https://assistant.makarov-b24.ru/healthz`. После изменения автозапуска/сетевых правил или обновления Windows обязательно повторить холодный контроль: перезагрузка хоста, не входить в Windows, дождаться запуска ВМ, проверить SSH, HTTPS и затем закрытую крышку на AC. HTTPS после настройки проверен владельцем с ПК; отдельный холодный ребут всей новой HTTPS-схемы ещё не зафиксирован. Если /healthz отдаёт 404 с действительным TLS, сначала проверить DNS (публичный VPS намеренно возвращает 404), затем локальный vhost; если connection reset/timeout, проверить слушатель 443 Windows, portproxy, связь хост → гость, firewall и службу Apache.

## 9. Статус проекта, интеграции и следующие этапы

**Точка завершения 25.12.2026:** домашняя серверная часть работает на штатном локальном HTTPS, Windows-клиенты и колонка используют новый домен, все активные серверные вызовы OpenAI/Spotify настроены на выборочный SOCKS5, OpenRouter доступен для будущей интеграции, исходный экземпляр остановлен. Пользователь подтвердил функциональную работу после миграции и после обновления громкости колонки. Это текущая рабочая конфигурация, а не подготовительный стенд. Не возобновлять старый экземпляр одновременно с новым.

### 9.1. Источник, резервный снимок и размещение проекта

Исходный проект (остановленная резервная копия): /var/www/ai.makarov-b24.ru/web/AI-ASSistant на VPS. В каталоге исходника нет действующей локальной Git-истории; соответствие упоминаемому GitHub-репозиторию пока не проверено. Общий DocumentRoot старого сайта и .htaccess используются также другими проектами; не копировать целиком сайт или его чужие конфигурации.

Миграционный архив создан на VPS без остановки сервисов; SQLite сняты через штатный .backup в режиме read-only. Архив передан через scp -3 по SSH с основного ПК, SHA256 совпал. Размер 470477828 Б (~448,7 МиБ), SHA256: 52b894c950eddea497bf98e008c7bc23f20f84571a052bd5fbf2777384b07061.

| Объект | Путь |
|---|---|
| Исходный миграционный архив VPS | /home/dev/ai-assistant-migration-20261225-011126/ai-assistant-migration-20261225-011126.tar.gz |
| Архив в домашней Ubuntu | /home/dev/.local/state/ai-assistant-migration/ai-assistant-migration-20261225-011126.tar.gz |
| Staging в домашней Ubuntu | /home/dev/.local/state/ai-assistant-migration/staging-20261225-011126, 0700 dev:dev |
| Основное дерево исходников | /var/www/assistant.makarov-b24.ru/web/AI-ASSistant/ |
| Рабочие данные, runtime, ключи подписи | /home/dev/.local/share/ai-assistant/ (0700 dev:dev, секреты 0600) |
| Домашний Apache DocumentRoot | /var/www/assistant.makarov-b24.ru |
| Родительские rewrite rules | /var/www/assistant.makarov-b24.ru/.htaccess и /var/www/assistant.makarov-b24.ru/web/.htaccess |

Архив содержит проект, локальные конфиги, базы, модель Vosk, опубликованные ZIP/Setup, действующие ключи подписи, user-unit, строку cron, старые vhost и .htaccess как справочный материал. В staging находятся MANIFEST.sha256 (186/186 OK), docs/DEPENDENCIES.txt, OWNERSHIP_PERMISSIONS_ACL.txt, SQLITE_CHECKS.txt, EXCLUSIONS.txt, RESTORE-NOTES.md. 5 рабочих баз integrity_check/quick_check = OK. Дополнительный legacy spotify/spotify.sqlite (0 байт) не является рабочей БД; рабочие БД Spotify в spotify/storage/. Архив и staging сохранены неизменными: содержат секреты, не публиковать, не помещать в DocumentRoot и не переносить в Git. Исторические WAV, старые резервные копии, воспроизводимые venv/lib, системные TLS/SSH-ключи и посторонние проекты не переносились. Исключённые архивы сохранены на источнике, а не уничтожены. Удаление временного Spotify-токена на обеих системах отдельно не подтверждено.

**Финальная проверка данных и сохранённый откат.** На VPS сделан второй защитный снимок изменяемых данных: `/home/dev/ai-assistant-final-migration-20261225-022344/ai-assistant-final-migration-20261225-022344.tar.gz` (597458 Б, SHA256 `1c06d147a14cf62ba2c6383abaeafa51606bfa33d5e563ff6ab341a057522e8e`, 20 файлов в манифесте, все пять SQLite integrity_check/quick_check OK). По сравнению с исходным снимком не изменились код, токены, конфиги, подписанные артефакты и очереди; изменения только в техническом журнале чата и журнале станции из-за прежнего retention (44→26 и 6→5 записей, без новых записей). Нет незавершённых команд/воспроизведения. Владелец решил не переносить второй снимок поверх уже работающей домашней копии: исходный перенос был актуален по функциональным данным. Финальный архив остаётся страховочной копией на VPS, не источником истины для текущей системы.

Старый экземпляр окончательно остановлен: `ai-assistant-preview-voice.service` inactive/disabled, порты 18764/18765 закрыты; строка cron `chat-logs.php --purge` закомментирована маркером `# PAUSED-FOR-MIGRATION`; старый `AI-ASSistant/.htaccess` закрывает маршруты правилом `Require all denied` (403). Остальные маршруты сайта, Apache, SSH, экспорт сертификата и API-туннель сохранены. Комплект отката на VPS: `/home/dev/ai-assistant-stopped-20261225-022840/` (0700), в нём исходный .htaccess, резервная копия crontab, STOPPED-STATE.txt, `resume-old-ai-assistant.sh` (0700). Не запускать его без решения владельца: сначала остановить писателей дома, снять **свежие** SQLite/конфиги (после переключения появятся новые данные, а старые токены могут устареть), синхронизировать на VPS, вернуть клиентские маршруты, после этого поднять старую копию. Сохранить прочие проекты. Архивы содержат закрытые данные и не должны публиковаться. 

### 9.2. Домашнее runtime-окружение и работающие сервисы

- Apache 2.4.58, mpm_prefork + mod_php, ssl/rewrite; PHP 8.3.6 из штатных Ubuntu repo, стороннего PPA нет. Установлены php8.3-cli, libapache2-mod-php8.3, php8.3-curl, php8.3-mbstring, php8.3-intl, php8.3-sqlite3, php8.3-xml, php8.3-gd, php8.3-zip, php-imagick. Источник использовал 8.2.35; тесты на 8.3 успешны. Нет необходимости устанавливать MySQL, Node.js, Nginx и неиспользуемые расширения для текущей серверной части.
- Python 3.12.3, /home/dev/.local/share/ai-assistant/preview-asr/venv (без pip, --system-site-packages); точные зависимости в preview-asr/lib: vosk 0.3.45, websockets 17.4, requests 2.34.2, srt 3.5.3, tqdm 4.70.2, certifi 2026.11.20, cffi 2.1.1, charset_normalizer 3.5.3, idna 3.22, urllib3 2.8.1, pycparser 3.12, дополнительно PySocks 1.7.1 для SOCKS5. Глобальный pip --break-system-packages не использовался. Клиентские зависимости tinytuya/pyvidaa/новый cryptography устанавливались временно только в тестовом каталоге и удалены; не смешивать с runtime сервера.
- Создана группа aiweb; применены исходные права/ACL по манифесту (acl 2.3.2 установлен). WWW-процессу даны точечные права, он не владеет всем проектом. Для storage нужны исходные режимы 2770/0660, ACL на openai.local.php и chat-command.lock. Не расширять права ко всему home/dev.
- Пользовательский unit: /home/dev/.config/systemd/user/ai-assistant-preview-voice.service, daemon-reload/enable/start выполнены; active/enabled, Linger=yes для dev, слушает только 127.0.0.1:18764/18765, при проверке ~198 МиБ RAM, MemoryMax=600M. Unit работает от dev; Python обслуживается через локальные PHP-прокси, не пробрасывать эти порты в LAN/WAN.
- Cron для dev на последней прямой проверке перед переключением не был активирован; техническая строка `* * * * * /usr/bin/php /var/www/assistant.makarov-b24.ru/web/AI-ASSistant/spotify/scripts/chat-logs.php --purge # spotify-ai-log-retention` относится к диагностическому журналу Spotify, а не ко всей истории разговоров. После изменения retention актуальный crontab не показан: проверить `crontab -l` и реализацию purge до любых правок, не включать старую строку вслепую (см. §9.5).
- При последней инвентаризации `debug_audio: true` в station.json: диагностические WAV записываются в preview-asr/audio-capture/. Исторические WAV не переносились. Текущее значение после ревью проверять по конфигу без вывода секретов; при росте диска не путать эти записи с текстовой историей, которую владелец решил сохранять.
- На момент запуска в восстановленных станционных БД не было активных pending/processing/transcribing заданий, все 4 playback-задания played; запуск прошёл без обращения к реальным устройствам/вызова OpenAI, хеши Spotify БД не изменились.

Управление приложением из SSH-сессии dev:

```bash
systemctl --user status ai-assistant-preview-voice.service --no-pager
journalctl --user -u ai-assistant-preview-voice.service -n 50 --no-pager
ss -ltn | grep -E ':18764|:18765|:1080|:443'
crontab -l
```

### 9.3. Домены, маршруты и результаты smoke-тестов

Домашний HTTPS VirtualHost /etc/apache2/sites-available/assistant.makarov-b24.ru.conf подключён к основному DocumentRoot, AllowOverride All для него; TLS current/* и /healthz Alias сохранены. Безопасное логирование Spotify spotify_ai_safe, split-логирование без query string для Spotify; PHP display_errors/display_startup_errors off, log_errors on, ошибки в /var/log/apache2/assistant-error.log. Прямые внешние /web/... заблокированы 404, внутренние Apache rewrites работают. Старые vhost не устанавливались целиком; технический публичный vhost нового домена по-прежнему отдаёт 404 вне ACME, а маршруты старого AI-ASSistant закрыты; остальные проекты VPS сохранены.

При первоначальном развёртывании домен и пути изменены точечно (последующие изменения прокси и клиентов — ниже):
- spotify/src/spotify-oauth.php — SPOTIFY_ROOT, новый callback;
- spotify/public/guide.php, button-animations.php, spicetify-vosk.php — серверные URL;
- spotify/client/spicetify/music-ai.js — URL API для Spicetify;
- preview/voice-server.service — абсолютные пути (установленный user-unit также с новым путём).

Проверены: /healthz = assistant-server-local-ok, доверенный TLS; публичные проектные маршруты /AI-ASSistant/spotify/, guide/, Vosk resources, windows/latest.json и preview/latest.json, опубликованные ZIP/Setup (200). Закрытые конфиги, SQLite, исходники, скрипты, README/AGENTS/docs, .gitignore/.htaccess/.github и прямые ссылки на закрытые каталоги — 403; прямые внешние /web/... — 404. Голосовые маршруты без/с неверным Bearer — 401, закрытые Spotify API без авторизации — 401/403. PHP warning не попал в HTTP-ответ; метка в query string Spotify не появилась в access logs. Не включать display_errors или широкое раскрытие DocumentRoot ради отладки. Не удалять защитные правила при последующих правках.

Тесты на PHP 8.3 после первоначального развёртывания: lint 37/37, PHP 5/5 с E_ALL без warning/deprecation; после добавления прокси lint 38/38, PHP 5/5; Preview 117/117; Windows 13/13. Безопасность проверена: временные БД/директории, mock и loopback; рабочие БД/секретные файлы во время тестов не менялись. При переносе исходные подписанные latest.json, ZIP, Setup были проверены по манифесту и не редактировались вручную. Владелец подтвердил, что адреса Windows-клиентов впоследствии обновлены и приложения работают с домашним сервером. Точные версии/хеши последних клиентских сборок и порядок публикации здесь не подтверждены: проверять исходники и подписанные манифесты в действующем проекте. Не перезаписывать подписанные артефакты вручную.

Spotify OAuth: пользователь подтвердил добавление нового URI в Developer Dashboard:
- https://assistant.makarov-b24.ru/AI-ASSistant/spotify/oauth/spotify/callback
- старый https://ai.makarov-b24.ru/AI-ASSistant/spotify/oauth/spotify/callback сохранялся для возможного отката; старый экземпляр сейчас заблокирован.

Работа Spotify в новом контуре подтверждена владельцем. При диагностике OAuth различать переход браузера на /authorize и серверный POST /api/token (через прокси); браузеру нужен локальный HTTPS callback. Браузер должен разрешать домен через локальный DNS, а не через внешний прокси.

### 9.4. Внешние интеграции приложения

| Интеграция | Серверные HTTP-клиенты | Маршрут |
|---|---|---|
| OpenAI Responses, POST /v1/responses | spotify/src/openai.php | через SOCKS5h |
| OpenAI audio transcriptions, POST /v1/audio/transcriptions | preview/transcribe.py, spotify/src/voice-debug.php | через SOCKS5h (PySocks 1.7.1 / PHP cURL) |
| Spotify Web API, /v1/* | spotify/src/spotify-player.php (SpotifyPlayer::api()), spotify/src/spotify-oauth.php (spotifyDeviceCount()), диагностический spotify/scripts/spotify-devices.php | через SOCKS5h |
| Spotify OAuth token/refresh, POST /api/token | spotify/src/spotify-oauth.php (spotifyJson(), spotifyTokenRequest(), spotifyAccessToken()) | через SOCKS5h |
| OpenRouter | spotify/config/openrouter.local.php содержит локальный ключ, активного рантайм-клиента нет; GET /api/v1/key уже проверен | направление разрешено, интеграцию не активировать без задачи |
| К собственному HTTPS и LAN, loopback PHP ↔ voice worker | Клиенты Windows, колонка, voice-proxy.php/station-commands.php/station-playback.php, LAN-устройства | напрямую, не через SOCKS5 |

OpenAI-ключ в spotify/config/openai.local.php и preview-asr/openai-key.txt при проверке совпадал, значения не выводились. API-транскрипция включена; локальная Vosk-модель присутствует. Браузерный Spotify /authorize переходит напрямую; i.scdn.co (обложки), open.spotify.com и xpui.app.spotify.com — клиентские ресурсы, не требуются в серверном PermitOpen. В коде PHP cURL автоматические редиректы не включены; при добавлении HTTP-клиентов учитывать перенаправления, allowlist и запрет прямого fallback. Транспортные тесты, эффективные ограничения и команды диагностики — §6.6. Не расширять проксирование на всю ОС.

### 9.5. Хранение данных и retention

Владелец подтвердил выполнение серверным агентом исправления, исключающего автоматическое удаление истории голосовых команд. **Пользовательские фразы должны сохраняться бессрочно**, пока владелец не решит иначе; не возвращать прежний 24-часовой retention истории при рефакторинге. Точный итоговый diff/изменения тестов этого исправления в данном документе не проверялись: при работе с ним сверять фактический код и документацию проекта.

| Рабочая БД (относительно соответствующего каталога из §9.1) | Назначение и существенные ограничения |
|---|---|
| spotify/storage/spotify.sqlite | chat_command/chat_selection — постоянная история Spotify запросов/ответов/выборов; chat_state, spotify_recent — состояние и кэш; spotify_token — OAuth. Данные не чистились по времени. context_count ограничивает контекст модели, а не хранение. |
| spotify/storage/chat-log.sqlite | Технические события выполнения (не история разговоров). Прежний retention 24 ч в purgeChatLogs()/openChatLogs() и scripts/chat-logs.php --purge; актуальную политику проверять отдельно, не считать отключённой из-за исправления голосового журнала. |
| preview-asr/station-journal.sqlite | Текст голосовых фраз (включая итог транскрипции). Ранее purge_journal() в preview/station_store.py и StationWorker._maintenance() в preview/station_worker.py очищали записи старше 24 ч и recent_journal() показывал только последние 24 ч. Именно удаление истории было признано нежелательным; владелец подтвердил исправление. Проверить новую реализацию чтения/хранения по коду. |
| preview-asr/station-events.sqlite | Служебная очередь команд. Ранее строки оставались, текст очищался после ACK/статуса expired/done; home_ttl ограничивает актуальность доставки, а не должен удалять пользовательскую историю. |
| preview-asr/station-playback.sqlite | Очередь WAV (BLOB до 8 МиБ); TTL/lease меняют доступность заданий, а не удаляют BLOB. По последней инвентаризации фоновой очистки аудио не было; потенциальный рост диска — отдельная задача. |

Не переносить retention технических очередей/логов на историю диалогов. Не делать прямые копии SQLite при активных писателях; использовать .backup, согласованную паузу для консистентного снимка нескольких БД и integrity_check. Последние снимки на VPS уже устаревают после живого использования нового экземпляра. Регулярного резервного копирования и восстановления всей рабочей конфигурации пока не проверяли.

### 9.6. Колонка Mini 2: сеть, время, клиент и громкость

**Рабочая топология:** колонка находится в отдельном сегменте Keenetic (Alice-Root, 192.168.2.12), а не в подсети Hyper-V. SSH с ПК — существующий алиас `alice` (порт 2222 колонки); ADB `192.168.2.12:5555`. Эти средства администрирования не используются для доставки пользовательских голосовых запросов. Клиент напрямую обращается к домашнему приложению: имя TLS/SNI `assistant.makarov-b24.ru`, фиксированный адрес соединения `192.168.1.44:443` → Windows portproxy → Ubuntu. Не подставлять IP Ubuntu в URL и не отключать TLS. На Keenetic сохранять разрешение только нужного TCP 443 от станции к хосту выше Alice-Block, на Windows — вход для адреса станции к 443 (точные имена и действующие правила проверять на хосте, не создавать их на основном ПК). Общий доступ колонки в интернет не требуется. Никаких WAN-пробросов на ноутбук.

- Клиент Go `/data/opt/pulsar-test/pulsar-client` — транспорт HTTPS/очередь playback, маршруты `/AI-ASSistant/preview/voice/recognize`, `playback/next` и `playback/ack`. WAV для колонки может поступать напрямую через серверную очередь без ретрансляции ПК; Windows Preview отдельно принимает команды умного дома через commands/next|ack. Перенос логики умного дома с ПК на Ubuntu не завершён в рамках текущей задачи.
- Rust `/data/opt/pulsar-test/assistant_frontend` — VQE/wake, микрофон, кнопки/индикация и воспроизведение. Автозапуск `/etc/init.d/S99zzassistant`, журнал `/data/opt/pulsar-test/assistant-run.log`. Сохранять существующий Bearer и CA, системную прошивку и штатные vendor-библиотеки. Не переносить секреты в Git.
- Критическая зависимость HTTPS: правильное UTC-время на колонке. После ребута несинхронизированные часы приводили к TLS x509 not yet valid. `chronyd` уже установлен; конфиг `/etc/chrony.conf`. Рабочий NTP: **194.190.168.1:123/UDP**; отдельное разрешающее правило для этого адреса на Keenetic в изолированном сегменте. Проверка `chronyc sources -v`: ^* 194.190.168.1, Reach 77; `chronyc tracking`: Leap status Normal, Stratum 2. Прежний pool ntp.yantp.net и попытки NTP через Windows/другие источники не синхронизировали станцию. Не открывать общий интернет и не отключать TLS; при сбросе часов сначала проверить chronyc и правило UDP. Фактическую постоянную строку server в конфиге перепроверить (владелец подтвердил дальнейшую работу после перезагрузок; явный вывод итогового файла не сохранён). Windows NTP не нужен для этой схемы: если остались экспериментальные настройка W32Time/NtpServer и правило Assistant NTP Station, проверить необходимость отдельно, не менять время Windows вслепую.
- Последний патч запоминания громкости: общий мастер-уровень в `/data/opt/pulsar-test/volume.txt` (0..1), атомарная запись при изменении кнопками, восстановление до обработки событий на старте, 15% при отсутствующем/повреждённом файле. Кнопки изменяют уровень на 5 процентных пунктов (20 ступеней). Go-клиент, чувствительность микрофона, усиление сигналов/речи, TLS и сеть не изменялись. Владелец подтвердил работу после перезагрузки.

Диагностика с основного ПК (без секретов):

```powershell
ssh alice "date -u; chronyc sources -v; chronyc tracking"
ssh alice "/data/opt/pulsar-test/pulsar-client -check-server"
ssh alice "cat /data/opt/pulsar-test/volume.txt; grep -E '^VOLUME_(RESTORED|SAVE_ERROR|RESTORE_UNAVAILABLE)' /data/opt/pulsar-test/assistant-run.log"
```

Ожидается синхронизированное время, HOME_SERVER_OK, VOLUME_RESTORED=<уровень>%. Сверять уровень после изменения кнопками и отдельного ребута (`ssh alice "sync; reboot"`). Restore marker подтверждает вызов штатного микшера, фактическое воспроизведение проверяется на слух.

Канонический исходник колонки: [AI-ASSistant/station-mini2](https://github.com/jon4eg04/AI-ASSistant/tree/main/station-mini2). Патч транспорта: [home-server-patch](https://github.com/jon4eg04/AI-ASSistant/tree/main/station-mini2/home-server-patch). Патч громкости: [volume-patch](https://github.com/jon4eg04/AI-ASSistant/tree/main/station-mini2/volume-patch), коммит [1e438a0](https://github.com/jon4eg04/AI-ASSistant/commit/1e438a0fe4a69abf6e2f73872f03e7c26fcb79fd). Сборка со штатным pinned upstream Pulsar, Rust 1.99.1 / Zig 0.14.1 / ARMv7 hard-float glibc 2.23; 4/4 тестов состояния громкости и локальная симуляция установки/отката прошли. Готовые пакеты `alice-home-server-patch.zip`, `alice-volume-patch.zip` сохранены владельцу отдельно. Установщики проверяют SHA256 и оставляют независимые резервные копии `.home-migration-*` и `.volume-migration-*` в /data/opt/pulsar-test; откат соответствующего пакета `deploy.ps1 -Rollback` возвращает только его бинарник. Не использовать старые патчи поверх рабочего устройства без необходимости.

### 9.7. Следующие самостоятельные задачи

Миграция не требует продолжения или повторной синхронизации со старого VPS. Следующая рабочая сессия — по отдельному согласованному плану ревью AI-ASSistant и устранению выявленных проблем (не смешивать с миграцией или новой архитектурой). После исправлений — отдельная оценка Silero VAD/STT, реальной нагрузки, температуры и устойчивости. GPU-пасстру в Hyper-V не настроен, CPU-тесты в госте ограничены 6 vCPU; подбирать модели по измеренным скорости/качеству/памяти. Автоматические бэкапы, мониторинг и единая точка входа для оркестрации агентов — отдельные будущие задачи, не реализованные в рамках этого развёртывания. Перед любыми изменениями читать актуальные AGENTS/docs проекта, выбирать один этап плана, проверять его по тестам и поведению рабочего экземпляра. 

Этот публичный документ содержит конфигурацию, имена компонентов, пути и публичные домены, но не содержит реальных паролей, ключевого материала, SSID, MAC, буквального внешнего IP VPS, токенов, содержимого секретных файлов или архивов. Публичный IP VPS доступен по публичной A-записи, а фактический адрес для SSH — в скрипте cert-sync и ExecStart прокси-службы; не использовать разрешение локального домена для SSH. Публичный fingerprint SSH host key документирован для контроля идентичности. Не добавлять секреты в репозиторий.
