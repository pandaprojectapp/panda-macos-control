<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Panda MacOS Control">
</p>

<h1 align="center">Panda MacOS Control</h1>

<p align="center">
  <b>Вентиляторы, аккумулятор и диспетчер задач для Intel и Apple Silicon Mac — в одном бесплатном приложении.</b><br>
  Без лицензий, подписок, рекламы и телеметрии. Открытый исходный код.
</p>

<p align="center">
  <a href="https://github.com/pandaprojectapp/panda-macos-control/releases/latest"><img src="https://img.shields.io/github/v/release/pandaprojectapp/panda-macos-control?label=%D0%B2%D0%B5%D1%80%D1%81%D0%B8%D1%8F&color=00b4d8" alt="Версия"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Mac-Intel%20%7C%20Apple%20Silicon-0071c5" alt="Intel & Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/%D0%BB%D0%B8%D1%86%D0%B5%D0%BD%D0%B7%D0%B8%D1%8F-MIT-green" alt="MIT"></a>
  <img src="https://img.shields.io/badge/%D1%81%D0%B4%D0%B5%D0%BB%D0%B0%D0%BD%D0%BE%20%D1%81-Claude%20Code-d97757" alt="Сделано с Claude Code">
</p>

<p align="center">
  <img src="docs/screenshots/cooling-dark.png" width="49%" alt="Охлаждение, тёмная тема">
  <img src="docs/screenshots/battery-light.png" width="49%" alt="Батарея и питание, светлая тема">
</p>

---

## Зачем

Управление вентиляторами и лимит заряда на Mac обычно требуют двух разных платных утилит, а самое полезное в них спрятано за лицензией или подпиской. Panda MacOS Control делает и то и другое сам, бесплатно, и хранит все настройки только на вашем Mac.

Проект написан с нуля и не содержит кода других приложений.

> 🤖 **Приложение создано с помощью [Claude Code](https://claude.com/claude-code)** — ИИ-ассистента для программирования от Anthropic. Код, дизайн, тесты на реальном железе и эта страница сделаны в диалоге человека и ИИ.

## Возможности

### 🌀 Охлаждение
- Обороты каждого вентилятора: фактические, заданные контроллером, минимум и максимум.
- Температурные датчики (CPU, GPU, корпус) с цветовой индикацией и сортировкой.
- **Профили без ограничений:** режим «Авто» — задаёте диапазон температур «от / до», и вентиляторы плавно разгоняются от минимума до максимума; режим «Ручная кривая» — свои обороты.
- **Адаптивная кривая:** ниже «от» вентиляторами управляет сама macOS. С «от» профиль подхватывает их с текущих оборотов и плавно разгоняет до максимума к «до», а выше «до» держит максимум — профиль меняет только нужный участок. Обратно macOS получает вентиляторы на 3 °C ниже «от», чтобы они не переключались туда-сюда. Кривая видна на графике в редакторе профиля.
- Каждый вентилятор работает в своих аппаратных пределах.
- Защита: при 85 °C и выше вентиляторы принудительно крутятся на максимуме, какой бы профиль ни был задан. Если датчик пропал или приложение перестало отвечать, вентиляторы через несколько секунд возвращаются под управление macOS.

### 🔋 Батарея и питание
- **Лимит заряда 20–100%.** Лимит записывается в контроллер SMC и действует даже во сне, после выключения и когда приложение закрыто.
- **Разрядка до лимита при подключённом адаптере** — Mac работает от аккумулятора, не выдёргивая кабель.
- Полная зарядка, пауза на текущем уровне, «парусный» режим (не подзаряжать при небольшом падении заряда), защита от перегрева.
- Калибровка аккумулятора 100% → 10% → 100% → лимит, вручную или раз в 1–8 недель.
- Сводка: заряд, здоровье и ёмкость, циклы, адаптер, температура, мощность, графики.
- Предупреждение о неподходящей зарядке (оранжевый значок в строке меню): если адаптер даёт слишком низкое напряжение или мощность меньше нужной этому Mac.
- Сон: запрет сна (в том числе с закрытой крышкой), автоматическое включение сна при низком заряде или отключении адаптера, блокировка экрана и выключение звука.
- Режим энергосбережения (никогда / всегда / от аккумулятора / от сети) и список «прожорливых» приложений.
- **Планировщик:** лимит по часам и дням недели (например, 55% с 23:00 до 9:00, а днём — основной лимит), любой процент от 20 до 100, недельный календарь с наглядной картой периодов, разовые действия по времени, шаблоны и история. Планировщик работает и виден, когда включено «Управлять зарядкой». Panda предупреждает, если периоды пересекаются. Галочка «Держать до отключения адаптера» сохраняет набранный заряд, когда период кончился, а Mac ещё на зарядке: Panda не разряжает аккумулятор до нового лимита, но и не дозаряжает выше него. Удержание снимается при отключении адаптера и после сна Mac (во сне Panda не видит, отключали ли адаптер). Если поменять лимит, пока идёт период, Panda спросит: изменить период, пропустить его до конца или поменять только основной лимит.
- Управление из «Быстрых команд» и Терминала.

### 📊 Диспетчер задач
- Живые графики за 2 минуты: загрузка процессора, оперативная память (приложения / ядро / сжато, кэш, своп), встроенная видеокарта и дискретная видеокарта с видеопамятью. Если macOS усыпила дискретную карту ради экономии, Panda так и пишет и не будит её.
- Список всех процессов (включая системные) с поиском и сортировкой, как в Windows — по кнопке «Показать процессы».

### 🪶 Лёгкость
- В фоне (окно закрыто) — около 0,15% одного ядра и ~70 МБ памяти. С открытым окном — 2–3%.
- Список процессов в «Диспетчере задач» скрыт до нажатия «Показать процессы»: пока он закрыт, Panda не запускает ни одной сторонней утилиты.

### ✨ Удобство
- Значок в строке меню с температурой и/или зарядом. Левый клик — окно, правый — быстрое меню (профиль, лимит, режимы зарядки, сон).
- Светлая и тёмная тема, автозапуск при входе без лишних окон.

<p align="center">
  <img src="docs/screenshots/cooling-light.png" width="49%" alt="Охлаждение, светлая тема">
  <img src="docs/screenshots/charging-dark.png" width="49%" alt="Лимит заряда, тёмная тема">
</p>

## Совместимость

| | |
|---|---|
| macOS | 13 Ventura и новее (проверено на macOS 26 и macOS 27.2.1) |
| Процессор | Apple Silicon (M1–M5) и Intel |
| Мониторинг (датчики, обороты, процессы, аккумулятор) | любой Apple Silicon или Intel Mac с AppleSMC |
| Управление вентиляторами | MacBook Pro на Apple Silicon (0/1/2+ вентиляторов, поддержка `F*Md`/`F*md`, `Ftst` и zero-RPM) и `MacBookPro16,1` |
| Управление зарядкой | `BCLM` (Intel), `CHTE`/`CH0B` (Apple Silicon M1–M4), `CHIE`/`CH0I` (разрядка от сети). На новейших M5 + macOS 27 Apple убрала SMC-ключи лимита заряда (`BCLM`/`CHTE`/`CH0B` — используется встроенный лимит macOS, а разрядка через `CHIE` сохраняется). |

Запись в контроллер SMC на неподходящей модели Intel ограничена белым списком (`MacBookPro16,1`), а на Apple Silicon помощник при старте сам определяет доступные ключи и возможности железа (`CAPS`). На моделях без вентиляторов (MacBook Air) доступен мониторинг датчиков, батарея и диспетчер задач.

## Установка

1. Скачайте `PandaMacOSControl-1.2.3-apple-silicon.zip` (или `PandaMacOSControl-1.2.3.zip` для Intel) со страницы [**Releases**](https://github.com/pandaprojectapp/panda-macos-control/releases), распакуйте и перенесите `PandaMacOSControl.app` в «Программы».
2. Приложение не подписано сертификатом Apple Developer, поэтому при первом запуске macOS его заблокирует. Откройте **Системные настройки → Конфиденциальность и безопасность** и нажмите **«Всё равно открыть»**. Или выполните в Терминале:
   ```bash
   xattr -dr com.apple.quarantine /Applications/PandaMacOSControl.app
   ```
3. Для управления вентиляторами, зарядкой, сном и энергосбережением установите системного помощника: нажмите **«Нужен помощник»** вверху окна (или **«Установить…»** в оранжевой плашке) и введите пароль администратора. Пока помощника нет, эти функции недоступны, а мониторинг работает как обычно.
4. Советуем выключить «Оптимизированную зарядку» в **Системных настройках → Аккумулятор → ⓘ**, иначе macOS будет вмешиваться в лимит.

> Не запускайте одновременно другие программы управления зарядкой или вентиляторами — они будут спорить за одни и те же настройки контроллера.

## Команды и автоматизация

В «Быстрых командах» используйте действие «Открыть URL», в Терминале — сам бинарник:

| Действие | URL | Терминал |
|---|---|---|
| Лимит заряда 60% | `pandacontrol://limit/60` | `PandaFanControl --battery limit 60` |
| Полная зарядка | `pandacontrol://full-charge` | `--battery full-charge` |
| Пауза / обычный режим | `pandacontrol://pause`, `pandacontrol://resume` | `--battery pause`, `--battery resume` |
| Разрядить до лимита | `pandacontrol://discharge` | `--battery discharge` |
| Калибровка | `pandacontrol://calibrate` | `--battery calibrate` |
| Сон | `pandacontrol://sleep/block`, `pandacontrol://sleep/allow` | `--battery sleep block` |
| Энергосбережение | `pandacontrol://lowpower/always` (`never`, `battery`, `adapter`) | `--battery lowpower always` |
| Узнать заряд, лимит, состояние, температуру | — | `--battery get-level`, `get-limit`, `get-state`, `get-temp` |

Бинарник лежит в `PandaMacOSControl.app/Contents/MacOS/PandaFanControl`.

## Как это устроено

- `Sources/App` — приложение на SwiftUI: интерфейс, профили, логика зарядки, расписание.
- `Sources/SMCReader` — небольшая библиотека на C для чтения и записи ключей AppleSMC.
- `Sources/Helper` — системный помощник (LaunchDaemon, протокол v8). Принимает только узкий набор команд через локальный сокет (`PING`, `CAPS`, `APPLY`, `UPDATE`, `RESTORE`, `LIMIT`, `CHARGE`, `INFLOW`, `SLEEPBLOCK`, `LOWPOWER`), проверяет пользователя, определяет поддерживаемые ключи железа и сам возвращает вентиляторы, питание от сети и сон под управление macOS, если приложение перестало продлевать аренду.
- Ограничение и пауза заряда — на Intel ключ `BCLM` (с пересчётом под разницу между сырым процентом контроллера и процентом macOS), на Apple Silicon M1–M4 — ключи `CHTE` или `CH0B`/`CH0C` (при наличии), на новейших M5 + macOS 27 — встроенный лимит macOS (`charge=none`).
- Разрядка при подключённом адаптере — на Apple Silicon отключение притока через SMC `CHIE`/`CH0I` (с жёсткой арендой 30 с и защитой при заряде `<= 15%`), либо системное утверждение питания macOS `DisableInflow`.
- Настройки: `~/Library/Application Support/PandaFanControl/` (`presets.json`, `battery.json`).

## Сборка из исходников

Нужны Xcode Command Line Tools (Swift 5.9+).

```bash
git clone https://github.com/pandaprojectapp/panda-macos-control.git
cd panda-macos-control
./build.sh
open PandaMacOSControl.app
```

Тесты логики:

```bash
clang -Wall -Wextra -Werror -I Sources/Helper Tests/helper-tests.c -o .build/helper-tests && .build/helper-tests
swiftc Tests/charge-policy.swift Sources/App/ChargePolicy.swift -o .build/charge-policy-tests && .build/charge-policy-tests
swiftc Tests/system-monitor.swift Sources/App/SystemMonitor.swift -o .build/system-monitor-tests && .build/system-monitor-tests
swiftc Tests/fan-curve.swift Sources/App/FanCurve.swift -o .build/fan-curve-tests && .build/fan-curve-tests
clang -Wall -Wextra -Werror -I Sources/SMCReader/include -c Sources/SMCReader/SMCReader.c -o .build/SMCReader.o && swiftc -I Sources/SMCReader/include .build/SMCReader.o Tests/shared-target.swift Sources/App/FanCurve.swift Sources/App/Presets.swift Sources/App/Telemetry.swift -framework IOKit -o .build/shared-target-tests && .build/shared-target-tests
```

Если на машине с Command Line Tools без полного Xcode дефолтный `MacOSX.sdk` требует отсутствующий плагин `SwiftUIMacros`, `build.sh` автоматически выбирает установленный совместимый `MacOSX26.*.sdk`.

Иконку можно перерисовать скриптом `swift tools/icon/make-icon.swift` с последующим `iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns`.

## Доработать под себя с помощью ИИ

Хотите другой набор функций, свой язык интерфейса или поддержку другой модели Mac? Не обязательно разбираться в коде самому.

1. Скачайте исходники (`git clone` или **Code → Download ZIP**).
2. Откройте папку в ИИ-ассистенте: [Claude Code](https://claude.com/claude-code), Cursor, Codex или любом другом.
3. Дайте ему файл [`AI_PROMPT.md`](AI_PROMPT.md) — там описано, как устроено приложение, где что лежит, как собирать и тестировать и каких правил безопасности держаться. Для Claude Code достаточно скопировать его в `CLAUDE.md`, для Codex и Cursor — в `AGENTS.md`.
4. Опишите словами, что хотите изменить, и попросите собрать приложение.

## Удаление

1. Верните лимит заряда к 100%: `PandaFanControl --battery limit 100` (иначе последний лимит останется в контроллере).
2. Закройте приложение (правый клик по значку → «Выйти»).
3. Удалите помощника и настройки:
   ```bash
   sudo launchctl bootout system/local.pandafancontrol.helper
   sudo rm -f /Library/PrivilegedHelperTools/local.pandafancontrol.helper /Library/LaunchDaemons/local.pandafancontrol.helper.plist
   rm -rf ~/Library/Application\ Support/PandaFanControl
   ```
4. Удалите `PandaMacOSControl.app`.

## Благодарности

Огромное спасибо **[@KiselevP](https://github.com/KiselevP)** за поддержку Apple Silicon (M1–M5): работу с любым числом вентиляторов, управление зарядкой через `CHTE`/`CH0B`/`CHIE`, новый протокол помощника и тесты на реальном железе. Благодаря ему Panda MacOS Control работает не только на Intel.

## Отказ от ответственности

Приложение работает с контроллером SMC и системными настройками питания. Мы встроили проверки и автоматический возврат управления macOS, но вы используете программу на свой страх и риск.

## Лицензия

[MIT](LICENSE) © 2026 Panda Project. Пользуйтесь, изменяйте и делитесь бесплатно.

<p align="center">Сделано с 🐼 в <b>Panda Project</b></p>
