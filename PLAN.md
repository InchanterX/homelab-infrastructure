# План инфраструктуры

## Forgejo CI

- [ ] После проверки CI content-service собрать и опубликовать в Harbor версионированные образы для проверки Go-сервисов и публикации через BuildKit. Включить Git и Node.js для checkout, Go, golangci-lint, go-arch-lint и Helm для проверок, buildctl для публикации. Проверить pull из приватного проекта на уровне Kubernetes, закрепить образы по digest и убрать скачивание инструментов из каждого запуска.
