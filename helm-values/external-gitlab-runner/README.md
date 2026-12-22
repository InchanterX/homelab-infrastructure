# Runner для внешнего GitLab

Независимые Argo CD Application, AppProject, Helm release, namespace
`external-gitlab-runner` и секрет. Приложение не зависит от локального GitLab.
Версия chart совпадает с текущим runner: `0.95.0`.

## Группа wechad

Group runner создан в GitLab. Задания без тегов разрешены. Для заданий
с тегами runner должен иметь все теги, указанные в задании.

## Подключение

1. Внутренний адрес `kubsec-gitlab.innoca.local` по умолчанию — `10.10.146.253`.
   При смене адреса проверить его через `nslookup kubsec-gitlab.innoca.local` с активным VPN.
   Использовать доверенный профиль OpenVPN TUN
   со встроенными сертификатами и ключами, без внешних файлов и скриптов.
   Хранить профиль вне репозитория. Проверить контекст целевого кластера.

   ```sh
   kubectl config current-context
   ```

2. Из корня репозитория на Linux с kubectl и kubeseal выполнить

   ```sh
   bash scripts/external-gitlab-runner-secrets.sh ~/client.ovpn
   ```

   Ввести токен runner, нажать Enter для подтверждения IPv4 GitLab
   (или указать новый адрес), затем ввести логин и пароль VPN.
   Скрипт создаёт два SealedSecret локально. Он читает список Service во всех
   namespace и записывает один ClusterIP в service.yaml и values. Приоритет
   имеет действующий адрес gitlab-vpn, затем адрес из Git. Для первой установки
   скрипт ищет свободный IP рядом с адресом kubernetes.default (IPv4 .1,
   подсеть /28 или крупнее). Для другой схемы заранее задать свободный
   spec.clusterIP в service.yaml. Адрес резервируется только при синхронизации.
   При смене VPN-секрета
   после синхронизации перезапустить Deployment gitlab-vpn.
3. Проверить diff, закоммитить и отправить конфигурацию в `main`.
   Приложение находится в `argocd/workloads/external-gitlab-runner`, отдельно
   от общего списка `argocd/applications`. Один раз подключить родительское
   приложение по аналогии с GitLab:

   ```sh
   kubectl apply -f argocd/workloads/external-gitlab-runner/external-gitlab-runner.yaml
   ```

   Оно автоматически создаст AppProject и дочернее Application из `applications`.
4. Дождаться автоматической синхронизации `external-gitlab-runner`.
   Argo CD создаёт namespace, применяет SealedSecret и разворачивает Service,
   VPN и runner. При восстановлении из Git повторить шаг 3 с установленными
   Argo CD и Sealed Secrets. Нужны прежние ключи контроллера и доступный
   ClusterIP в диапазоне Service нового кластера. Если ключи утрачены,
   заново зашифровать секреты по шагу 2. Если IP занят или вне диапазона,
   выбрать свободный адрес в service.yaml и обновить hostAliases в values.
5. Проверить pod и логи:

   ```sh
   kubectl -n external-gitlab-runner get pods
   kubectl -n external-gitlab-runner logs deployment/gitlab-vpn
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

Один pod gitlab-vpn открывает туннель и пересылает TCP только к указанному
IPv4 GitLab на порт 443. TLS завершается на GitLab. Маршрут /32 находится
в сетевом пространстве pod. Шлюзу нужны NET_ADMIN, доступ к /dev/net/tun
в runtime и доступ к репозиториям Alpine для установки пакетов при старте.
Проверить в логах OpenVPN сообщение Initialization Sequence Completed.
При ошибке x509 потребуется цепочка CA GitLab. Отдельные внутренние registry,
S3 и другие домены через шлюз не маршрутизируются.

NetworkPolicy ограничивает вход на шлюз pod-ами этого namespace.
Исходящий доступ заданий к остальному homelab не ограничен этой политикой.
Перед запуском проверить, какие проекты группы могут выполнять задания.
Документация: [Helm chart](https://docs.gitlab.com/runner/install/kubernetes/),
[создание runner и authentication token](https://docs.gitlab.com/ci/runners/new_creation_workflow/).
