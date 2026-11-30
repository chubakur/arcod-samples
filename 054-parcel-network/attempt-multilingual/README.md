# Мультиязычный вариант 054 (заблокирован #69)

Здесь лежит спека, к которой стремился пример 054: три сервиса в одном модуле.

- `Hub` — node, SQL + очередь + kv;
- `Ledger` — `language: python`, SQL;
- `Relay` — `language: go`, kv + очередь, job `relayScan`.

Тела лежат по документированному пути `impl/<service>/<op>.<ext>`.

## Что происходит

```
$ arcod check
impl/create.mjs:1:1  error  A106  flat impl/create.mjs in a module with services in go and node and python
    hint: put each body under impl/<service>/<op> with the extension of its language (.mjs, .go, .py)
```

Файла `impl/create.mjs` нет: тело лежит в `impl/Hub/create.mjs`. Проверка
теряет путь в `implBodiesFor` (тот отдаёт `Record<op, body>`) и при нескольких
языках считает любое тело плоским.

`arcod build --impl` при этом собирает `service`, `service-ledger` и
`service-relay` и завершается успешно — ложное срабатывание только в
`check`, но именно на нём стоит CI.

Issue: https://github.com/chubakur/arcod/issues/69

Рабочий node-вариант — в родительском каталоге; он проходит `check`,
`build --impl` и `smoke.sh`.
