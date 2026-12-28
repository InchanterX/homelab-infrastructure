# Forgejo Actions

Родительское приложение `forgejo-application` подключает оба приложения из Git.
Сначала синхронизируется `forgejo-jobs` (wave 3), затем `forgejo-runner` (wave 4).
До заполнения `runner-auth.yaml` Deployment имеет ноль реплик.

## Регистрация

1. Создай приватный репозиторий в Forgejo и включи Actions в его настройках.
   В **Settings → Actions → Runners → Create new runner** создай постоянный
   runner с именем `homelab-k8s`. Адрес страницы для репозитория
   `https://git.faberge-eggs.ru/<owner>/<repo>/settings/actions/runners`.
   Не закрывай окно с UUID и токеном до завершения следующего шага.
2. На Linux с Bash, kubectl и kubeseal проверь текущий контекст и запусти
   из корня актуальной копии инфраструктурного репозитория

   ```bash
   kubectl config current-context
   bash scripts/forgejo-runner-secret.sh
   ```

   Введи UUID и токен из окна Forgejo. Скрипт скрывает ввод токена и записывает
   в `helm-values/forgejo/runner-auth.yaml` публичный UUID и зашифрованный токен.
   Шифрование привязано к Secret `forgejo-runner-auth` в namespace `forgejo-runner`.
   Не добавляй токен в открытом виде в Git и не передавай его через аргументы CLI.
3. Проверь diff, опубликуй изменения в `main` и дождись синхронизации
   `forgejo-application`, `forgejo-jobs` и `forgejo-runner`. При первой установке
   проверь готовность прав в namespace заданий до отправки задания.

   ```bash
   kubectl -n forgejo-jobs get role,rolebinding
   kubectl -n forgejo-runner get sealedsecret,pods
   kubectl -n forgejo-runner logs deploy/forgejo-runner -c runner --tail=40
   kubectl -n forgejo-runner logs deploy/forgejo-runner -c k8s-plugin --tail=40
   ```

4. В Forgejo проверь статус Online и метку `forgejo-k8s`.
   Для проверки добавь в подключённый репозиторий файл
   `.forgejo/workflows/runner-smoke.yaml` и запусти его вручную из Actions.

   ```yaml
   name: Runner smoke test
   on: workflow_dispatch
   jobs:
     smoke:
       runs-on: forgejo-k8s
       steps:
         - name: Check tools and internal HTTPS
           run: |
             set -eu
             node --version
             git --version
             test ! -e /var/run/secrets/kubernetes.io/serviceaccount/token
             curl -fsS --max-time 10 -o /dev/null https://git.faberge-eggs.ru/
             status=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' https://registry.faberge-eggs.ru/v2/)
             test "$status" = 401 || test "$status" = 200
   ```

   Для наблюдения за выполнением используй `kubectl -n forgejo-jobs get jobs,pods -w`.
   Ответ Harbor 401 допустим для запроса без авторизации.

## Эксплуатация

- Один постоянный runner выполняет до двух заданий одновременно. Для перехода
  на все репозитории организации создай регистрацию в настройках организации
  и повтори шаги 2–4. После проверки отзови старую регистрацию в Forgejo.
- Runner подключается к Forgejo по HTTPS. Входящий маршрут и отдельный
  публичный домен не требуются. При смене адреса Gateway обнови `gatewayIP`
  в `runner.yaml`. Локальные записи действуют в pod, резолвинг containerd
  на ноде настраивается отдельно.
- Локальный чарт использует официальный Forgejo Runner и сторонний
  [Kubernetes-плагин](https://github.com/eleboucher/runner-k8s-plugin/tree/v13.3.1)
  через экспериментальный интерфейс. Версии и digest образов обновляй вместе.
  Плагин получает токен ServiceAccount и права только на задания в
  `forgejo-jobs`. Регистрационный Secret монтируется только в runner.
- В `forgejo-jobs` не размещай другие приложения и секреты. NetworkPolicy
  закрывает входящие подключения к заданиям, исходящие подключения в сеть
  кластера остаются доступны. Используй только доверенные workflow.
- Стартовый образ содержит Node.js, Git и curl. Подбор Go toolchain,
  сборка образов и push в Harbor относятся к этапу переноса CI.
  Токен runner не даёт прав на публикацию в Harbor.

[Регистрация в Forgejo 15](https://forgejo.org/docs/v15.0/admin/actions/registration/)
