# TRANSFER — перенос на свой Mac и установка на iPhone

Для пользователя после копирования папки проекта на свой MacBook.

## 1. Подготовка папки
1. Удалите `.build/` — там кэши сборки и скачанные для справки исходники TaskNotes, они не нужны:
   ```bash
   trash .build
   ```
   (или просто удалите папку в Finder).
2. Откройте `SuperPooper.xcodeproj` двойным кликом. XcodeGen и другие инструменты не нужны.

## 2. Подпись своим Apple ID
1. Xcode → Settings → Accounts: добавьте свой Apple ID. Появится команда «<Имя> (Personal Team)».
2. Выберите проект `SuperPooper` в навигаторе → таргет **SuperPooper** → Signing & Capabilities → Team: ваш Personal Team. Стиль подписи — Automatically manage signing (уже включён).
3. То же самое для таргета **SuperPooperWidgets**.
4. Проверьте, что у обоих таргетов в Capabilities есть **App Groups** с группой `group.SuperPooperApp` (она берётся из entitlements). Если Xcode пишет, что группа не зарегистрирована, нажмите «+» в App Groups и отметьте её — Xcode зарегистрирует её на ваш аккаунт.

### Если Xcode пишет, что bundle ID или App Group заняты
Поменяйте **одну строку** в `Config/Shared.xcconfig`:
```
SP_BUNDLE_ID = SuperPooperApp
```
например, на `SP_BUNDLE_ID = SuperPooperApp.ismylvdya`. От неё автоматически строятся ID виджета (`….Widgets`), тестов и App Group (`group.…`). После смены — Product → Clean Build Folder и снова выбрать команду, если Xcode её сбросил.

## 3. Первый запуск на телефоне
1. Онбординг по шагам: выберите **папку vault** в iCloud Drive (сам vault Obsidian, внутри которого `TaskNotes/Tasks`) → доступ к Calendar → Reminders → уведомлениям → календари-якоря и листы «вспомнить в X». Inbox-лист не выбирайте — приложение его не трогает.
2. Папка задач и тег берутся из настроек по умолчанию (`TaskNotes/Tasks`, `🔫делишка`) — как в вашем `data.json`.
3. Всё это потом доступно в Settings → Sources.

## 4. Запуск на Mac с Apple Silicon

Из основного клона выполни `scripts/launch-mac.sh --install`. Затем выбери **SuperPooperApp** в **Apps** или найди его через Spotlight. Иконка лежит в `~/Applications`.

Иконка открывает готовую сборку, пока исходники, настройки сборки и Xcode прежние, а профили подписи действуют. При изменениях Xcode инкрементально собирает и подписывает тот же iOS-таргет. Достаточно SDK для iPhone и настроенной подписи Xcode. Сборка хранится в `.build/DerivedData-mac` и `~/Library/Application Support/SuperPooper/Mac Launcher`, где также лежит `launch.log`. Чтобы перейти на свежую сборку, сначала выйди из SuperPooperApp через `⌘Q`, затем открой иконку снова.

