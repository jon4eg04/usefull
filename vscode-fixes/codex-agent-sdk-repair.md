# Восстановление Codex Agent SDK в VS Code Remote SSH

Памятка для ситуации, когда Codex в VS Code на удалённом Linux-сервере внезапно выглядит как будто «удалился»:

- пропала история чатов;
- слетел логин в интерфейсе Codex;
- по `Sign in with ChatGPT` или при запуске Codex VS Code снова пытается что-то скачать и не может;
- на сервере при этом старые данные `~/.codex` остаются на месте.

## Что на самом деле ломается

Codex в нашей Remote SSH-схеме использует SDK, который VS Code Agent Host хранит здесь:

```text
~/.vscode-server/data/agent-host/sdk-cache/codex/<VERSION>/<PLATFORM>/
```

Например:

```text
/home/dev/.vscode-server/data/agent-host/sdk-cache/codex/0.149.1/linux-x64/
```

При обновлении VS Code может начать скачивать новую версию Codex SDK. Если скачивание с CDN на сервере не проходит, получается неприятное промежуточное состояние:

1. папка новой версии уже создана;
2. старая версия остаётся рядом;
3. новая версия пустая или недораспакованная;
4. служебного файла `.complete` нет;
5. VS Code считает SDK неустановленным и при каждом запуске снова пытается скачать его;
6. интерфейс Codex может показывать пустую историю и предлагать войти заново, хотя `~/.codex/auth.json` и сами сессии физически живы.

То есть в первую очередь не надо удалять `~/.codex` и не надо считать, что чаты потеряны.

---

## 1. Проверить, что данные Codex живы

Для пользователя `dev`:

```bash
ls -lah /home/dev/.codex
find /home/dev/.codex/sessions -type f 2>/dev/null | wc -l
ls -lah /home/dev/.codex/auth.json /home/dev/.codex/state_5.sqlite 2>/dev/null
```

Если есть `auth.json`, `state_5.sqlite` и файлы в `sessions`, данные Codex не удалены.

Дополнительно можно проверить базу:

```bash
sqlite3 /home/dev/.codex/state_5.sqlite "PRAGMA integrity_check;"
sqlite3 /home/dev/.codex/state_5.sqlite "SELECT COUNT(*) FROM threads;"
```

Ожидаемо:

```text
ok
```

и ненулевое количество `threads`.

Если история в интерфейсе пустая, но `threads` и rollout-файлы есть, сначала чинить Agent SDK. Не трогать базу и не удалять сессии.

---

## 2. Посмотреть версии SDK

```bash
ls -lah /home/dev/.vscode-server/data/agent-host/sdk-cache/codex/
find /home/dev/.vscode-server/data/agent-host/sdk-cache/codex -maxdepth 3 -type d | sort
```

Типичный симптом проблемы:

```text
0.146.0/        # старая полная версия
0.149.1/        # новая версия, созданная сегодня
```

При этом новая версия пустая или внутри нет нормального `linux-x64/node_modules/...`.

---

## 3. Узнать версию и точный URL, который хочет VS Code

Не угадывать URL вручную. Он лежит в `product.json` текущего VS Code Server.

Под `root` выполнить:

```bash
python3 - <<'PY'
import json, glob

for p in glob.glob('/home/dev/.vscode-server/**/product.json', recursive=True):
    try:
        with open(p) as f:
            d = json.load(f)
        c = (d.get('agentSdks') or {}).get('codex')
        if c:
            version = c['version']
            url = c['urlTemplate'].replace('{sdkTarget}', 'linux-x64')
            print(f'VERSION={version}')
            print(f'URL={url}')
    except Exception:
        pass
PY
```

Нужна запись с актуальной версией. Например:

```text
VERSION=0.149.1
URL=https://main.vscode-cdn.net/agent-sdk/codex/0.149.1/linux-x64.tgz
```

Если найдено несколько `product.json`, ориентироваться на версию, которую VS Code сейчас пытается создать в `sdk-cache/codex/`.

---

## 4. Скачать и распаковать SDK вручную

Пример для `0.149.1`. Версию и URL заменить на актуальные из предыдущего шага.

```bash
VERSION=0.149.1
URL=https://main.vscode-cdn.net/agent-sdk/codex/0.149.1/linux-x64.tgz
BASE=/home/dev/.vscode-server/data/agent-host/sdk-cache/codex
SDK="$BASE/$VERSION/linux-x64"

rm -rf "$BASE/$VERSION"
mkdir -p "$SDK"

curl -fL --retry 5 --retry-delay 2 \
  "$URL" \
  -o "/tmp/codex-$VERSION-linux-x64.tgz"

tar -xzf "/tmp/codex-$VERSION-linux-x64.tgz" -C "$SDK"

chown -R dev:dev "$BASE/$VERSION"
```

Проверить, что архив реально распаковался:

```bash
find "$SDK" -maxdepth 5 -type f | head -30
```

И отдельно проверить основной JS entrypoint:

```bash
test -f "$SDK/node_modules/@openai/codex/bin/codex.js" \
  && echo "SDK OK" \
  || echo "SDK ENTRYPOINT NOT FOUND"
```

Нужен результат:

```text
SDK OK
```

---

## 5. ОБЯЗАТЕЛЬНО создать `.complete`

Это критический шаг.

VS Code Agent Host определяет успешность установки SDK не только по наличию файлов. В каталоге платформы должен существовать служебный файл:

```text
.complete
```

Без него VS Code считает SDK недокачанным и снова лезет на CDN, даже если весь архив уже распакован вручную.

Создать:

```bash
touch "$SDK/.complete"
chown dev:dev "$SDK/.complete"
ls -lah "$SDK/.complete"
```

Итоговый путь должен выглядеть примерно так:

```text
/home/dev/.vscode-server/data/agent-host/sdk-cache/codex/0.149.1/linux-x64/.complete
```

Именно отсутствие `.complete` было причиной, почему после ручной распаковки Codex всё равно продолжал пытаться скачать SDK заново.

---

## 6. Перезапустить VS Code Remote

Сначала достаточно:

```text
Ctrl+Shift+P
→ Developer: Reload Window
```

Если Agent Host продолжает жить со старым состоянием:

```text
Ctrl+Shift+P
→ Remote-SSH: Kill VS Code Server on Host...
```

После этого заново подключиться к серверу.

Если всё сделано правильно, Codex перестаёт пытаться скачать SDK и снова запускается нормально.

Если `/home/dev/.codex/auth.json` сохранился, существующая авторизация обычно подхватывается обратно. История чатов также должна вернуться, если сессии и `state_5.sqlite` были целы.

---

# Быстрая процедура на будущее

Если на другом сервере внезапно исчез Codex/история/логин:

```bash
# 1. Данные живы?
ls -lah /home/dev/.codex
find /home/dev/.codex/sessions -type f 2>/dev/null | wc -l

# 2. Какие SDK-версии есть?
ls -lah /home/dev/.vscode-server/data/agent-host/sdk-cache/codex/
find /home/dev/.vscode-server/data/agent-host/sdk-cache/codex -maxdepth 3 -type d | sort

# 3. Есть ли .complete у новой версии?
find /home/dev/.vscode-server/data/agent-host/sdk-cache/codex -name .complete -ls
```

Если новая версия появилась, но пустая или без `.complete`:

1. получить `VERSION` и `URL` из `product.json`;
2. удалить только каталог этой недокачанной версии;
3. скачать `.tgz` вручную;
4. распаковать в `<VERSION>/linux-x64/`;
5. проверить `node_modules/@openai/codex/bin/codex.js`;
6. создать `linux-x64/.complete`;
7. выставить владельца `dev:dev`;
8. перезапустить Remote VS Code.

---

# Что не делать

Пока `~/.codex/sessions` и `state_5.sqlite` существуют, не надо:

- удалять `~/.codex`;
- удалять `state_5.sqlite`;
- удалять `sessions`;
- перелогиниваться десять раз в надежде, что это исправит SDK;
- ставить глобальный `codex` через npm вместо восстановления Agent Host SDK;
- ковырять `session_index.jsonl` до проверки SDK;
- удалять рабочую старую версию SDK без необходимости.

Старая рабочая версия может спокойно лежать рядом с новой и служить запасным вариантом.

---

# Наш реальный случай 09.09.2026

На сервере `stiffyarn`, пользователь `dev`:

```text
/home/dev/.vscode-server/data/agent-host/sdk-cache/codex/
├── 0.146.0/    # старая рабочая версия
└── 0.149.1/    # новая версия, которую автообновление не смогло скачать
```

При этом были целы:

```text
/home/dev/.codex/auth.json
/home/dev/.codex/state_5.sqlite
/home/dev/.codex/sessions/
```

В `state_5.sqlite` находились все 10 тредов, то есть история физически не пропадала.

VS Code хотел скачать:

```text
https://main.vscode-cdn.net/agent-sdk/codex/0.149.1/linux-x64.tgz
```

После ручного скачивания и распаковки Codex всё ещё пытался скачать SDK повторно. Окончательно проблема исчезла только после создания:

```text
/home/dev/.vscode-server/data/agent-host/sdk-cache/codex/0.149.1/linux-x64/.complete
```

После этого Codex снова заработал.

См. также общую настройку Codex + VS Code Remote SSH + прокси: [`../codex-vscode-ru-server.md`](../codex-vscode-ru-server.md).
