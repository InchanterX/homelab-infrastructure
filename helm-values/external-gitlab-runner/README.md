# Runner для внешнего GitLab

Независимые Argo CD Application, AppProject, Helm release, namespace
`external-gitlab-runner` и секрет. Приложение не зависит от локального GitLab.
Версия chart совпадает с текущим runner: `0.95.0`.

## Группа wechad

Group runner создан в GitLab. Задания без тегов разрешены. Для заданий
с тегами runner должен иметь все теги, указанные в задании.

## Подключение

1. Проверить доступ через OpenVPN из pod в целевом namespace после его создания.
   Для предварительной проверки можно использовать namespace `default`.

   ```sh
   kubectl run external-gitlab-check --image=curlimages/curl:8.12.1 --restart=Never --rm -i -- --max-time 10 -sSI https://kubsec-gitlab.innoca.local/users/sign_in
   ```

   При ошибке разрешения имени проверить доступ к корпоративному DNS через VPN
   и пересылку запросов зоны `innoca.local` в CoreDNS. При ошибке доверия
   к сертификату запросить публичную цепочку корпоративного CA.
2. На машине с Bash, kubectl, kubeseal и доступом к нужному кластеру выполнить:

   ```sh
   bash scripts/external-gitlab-runner-secrets.sh
   ```

   Скрипт показывает текущий context, скрыто запрашивает токен и создаёт
   SealedSecret с привязкой к имени и namespace. На диск записывается только
   шифротекст. По умолчанию используется контроллер `sealed-secrets-controller`
   в `infrastructure-dev`; переопределение через `CONTROLLER_NAME` и
   `CONTROLLER_NAMESPACE`. Скрипт заменяет только секрет этого runner и его
   список ресурсов, существующие секреты GitLab не затрагивает.
3. Проверить diff, закоммитить и отправить конфигурацию в `main`.
   Приложение находится в `argocd/workloads/external-gitlab-runner`, отдельно
   от общего списка `argocd/applications`. Один раз подключить родительское
   приложение по аналогии с GitLab:

   ```sh
   kubectl apply -f argocd/workloads/external-gitlab-runner/external-gitlab-runner.yaml
   ```

   Оно автоматически создаст AppProject и дочернее Application из `applications`.
4. В Argo CD вручную синхронизировать `external-gitlab-runner`.
   Автосинхронизация отключена. Секрет применяется раньше Helm-ресурсов.
5. Проверить pod и логи:

   ```sh
   kubectl -n external-gitlab-runner get pods
   kubectl -n external-gitlab-runner logs deployment/external-gitlab-runner
   ```

   Проверить статус online и запустить задание в проекте группы `wechad`.
   В логе сверить ID исполнителя с созданным runner.

   ```yaml
   runner-smoke:
     image: alpine:3.22
     script:
       - echo 'External runner works'
   ```

## Ограничения

Kubernetes executor создаёт pod на каждое задание в отдельном namespace.
Одновременно запускаются максимум два задания. Privileged выключен,
RBAC ограничен namespace; Docker-in-Docker с privileged требует отдельного решения.
Кеш S3, приватный CA и VPN здесь не настроены.

Namespace не изолирует сеть и ноды от остального homelab. NetworkPolicy в этом
приложении пока нет: ограничения исходящего трафика нужно настроить под известные
адреса GitLab, registry и зависимости, с учётом возможностей CNI.
Внешнему GitLab не нужен входящий доступ к Kubernetes API или ingress runner;
runner и job pod должны иметь исходящий доступ к GitLab и используемым сервисам.

Документация: [Helm chart](https://docs.gitlab.com/runner/install/kubernetes/),
[создание runner и authentication token](https://docs.gitlab.com/ci/runners/new_creation_workflow/).
