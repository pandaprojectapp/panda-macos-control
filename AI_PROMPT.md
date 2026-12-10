# Промт для ИИ-ассистента: Panda MacOS Control

> **Как пользоваться.** Хотите доработать приложение под себя с помощью ИИ (Claude Code, Cursor, Codex, ChatGPT и т.п.)? Дайте ему этот файл первым сообщением или положите его копию в корень репозитория под именем `CLAUDE.md` (Claude Code) или `AGENTS.md` (Codex, Cursor и др.) — ассистент прочитает его сам. Затем просто опишите, что хотите изменить.

---

Ты работаешь с исходным кодом **Panda MacOS Control** (ветка `apple-silicon`) — бесплатного приложения для строки меню Apple Silicon (M1–M5+) и Intel Mac. В нём три раздела: **Охлаждение** (профили вентиляторов), **Диспетчер задач** (CPU, память, GPU, процессы) и **Батарея и питание** (лимит заряда, разрядка от сети, сон, энергосбережение, расписание). Интерфейс на русском. Пользователь может не быть программистом: объясняй просто и коротко.

## Главные правила

1. **Безопасность железа важнее всего.** Приложение пишет в контроллер SMC (вентиляторы, заряд/адаптер). Не убирай проверки, ограничения значений, защитный порог батареи `<= 15%` при разрядке через `CHIE` и автоматический возврат управления macOS. Неверная запись может остановить вентиляторы или оставить Mac без питания от сети.
2. **Поддержка моделей и автодетекция железа.** На `arm64` разрешены модели `Mac*` с обязательной автодетекцией возможностей (`detectCapabilities` в `Sources/Helper/main.c`): `FNum` (0–8 вентиляторов), `F*Md`/`F*md`, `Ftst`, динамические CPU-датчики (`TVC0`, `TCMb`, `Tp**`, `Te**`), бэкенды зарядки (`BCLM` / `CHTE` / `CH0B` / `ChargeInhibit` / `none`) и адаптера (`CHIE` / `CH0I` / `none`). На `x86_64` запись по-прежнему ограничена `MacBookPro16,1`. Проверки в `Sources/Helper/main.c`, `Helper.supported` в `Battery.swift`, `FanTrial.swift`.
3. **Лёгкость.** Приложение рассчитано на слабые MacBook Air. В фоне оно потребляет ~0,15% CPU. Не добавляй частые таймеры, анимации через `TimelineView`, запуск внешних утилит в цикле, лишние перерисовки. Таймеры добавляй в `RunLoop.main` с режимом `.common` (иначе они замирают, пока открыто меню, и профиль вентиляторов слетает).
4. **Минимальные изменения.** Используй то, что уже есть в коде (компоненты `PandaCard`, `RangeBar`, `NumberField`, `Palette`, `PillTabs` из `Theme.swift`). Не добавляй зависимости — проект собирается только системными средствами.
5. **Обе темы.** Любой новый элемент интерфейса должен хорошо выглядеть и в светлой, и в тёмной теме.
6. **После изменений** собери приложение (`./build.sh`) и запусти все 5 наборов тестов (см. ниже). Если меняешь логику зарядки — добавь случай в `Tests/charge-policy.swift`, если парсер/ограничения помощника — в `Tests/helper-tests.c`.

## Устройство проекта

```
Sources/App/            приложение (SwiftUI + AppKit)
  PandaFanControl.swift точка входа, AppState (профили, телеметрия, таймер 2 с, shutdown), значок и меню в строке меню, обработка URL
  DashboardView.swift   окно: шапка с вкладками, раздел «Охлаждение» (профили слева, вентиляторы и датчики справа)
  Presets.swift         модель профиля вентиляторов (с терпимым декодированием) и проверка значений (Preset.problem)
  FanCurve.swift        адаптивная кривая: ниже «От» вентиляторы у macOS, выше — профиль от оборотов в момент передачи (FanCurve.rpm, FanCurve.owner с гистерезисом), покрыт тестами
  Telemetry.swift       чтение датчиков и вентиляторов из SMC (одно общее соединение, 0–8 вентиляторов, автообнаружение датчиков M-серии и Intel)
  SensorTable.swift     таблица датчиков
  FanTrial.swift        проверка модели и возврат вентиляторов macOS
  Battery.swift         BatteryController: лимит, режимы, CAPS, аренды CHARGE/INFLOW, сон, энергосбережение, расписание, установка помощника, CLI --battery
  ChargePolicy.swift    чистая функция решения «заряжать / держать / разряжать», HelperCapabilities, планировщик периодов (покрыта тестами)
  BatteryViews.swift    раздел «Батарея и питание» (боковое меню и карточки)
  SystemMonitor.swift   данные аккумулятора (вкл. вложенный BatteryData и сотые °C) и адаптера (IOKit), CPU, память, GPU (Intel + AGX), список процессов, проверка зарядки
  MonitorViews.swift    раздел «Диспетчер задач»
  Theme.swift           общий стиль: цвета, карточки, кольцо батареи, вкладки, числовое поле
Sources/SMCReader/      библиотека на C для чтения/записи ключей AppleSMC (x86_64 и arm64) + module.modulemap
Sources/Helper/
  helper_logic.h        чистые функции парсинга команд v7 и ограничения RPM (покрыты тестами)
  main.c                root-помощник (LaunchDaemon local.pandafancontrol.helper)
Tests/                  тесты логики (helper-tests, charge-policy, fan-curve, system-monitor, shared-target) и диагностические утилиты
build.sh                сборка .app (автовыбор совместимого SDK при Command Line Tools без SwiftUIMacros, иконка, Info.plist, подпись ad-hoc, помощник внутри бандла)
helper.plist            описание LaunchDaemon
```

## Как это работает

- **Чтение** (датчики, обороты, аккумулятор) работает без прав администратора на любом Intel и Apple Silicon Mac.
- **Запись** делает только помощник, работающий от root. Приложение общается с ним через сокет `/var/run/pandafancontrol.sock` текстовыми командами: `PING`, `CAPS`, `APPLY <rpm0> [...]` / `UPDATE <rpm0> [...]` (аренда 8 с, поддержка `Ftst` и `F*Md`/`F*md`, zero-RPM), `RESTORE`, `LIMIT n` (`BCLM` 20–100), `CHARGE 0|1` (аренда 60 с для `CHTE`/`CH0B`/`ChargeInhibit`), `INFLOW 0|1` (аренда 30 с для `CHIE`/`CH0I` с отсечкой при заряде `<= 15%`), `SLEEPBLOCK 0|1` (аренда 30 с), `LOWPOWER b|c|a 0|1`. Помощник проверяет пользователя и диапазоны значений. При истечении аренды, потере датчиков или завершении демона управление вентиляторами, адаптером, зарядкой и сном возвращается macOS; при CPU ≥ 85 °C он ставит вентиляторам максимум (не отдаёт macOS).
- **Версия помощника** — строка `OK PandaFanControlHelper/7` (`Helper.version` в `Battery.swift` и ответ на `PING` в `main.c`). Если меняешь протокол, увеличь версию в обоих местах: приложение предложит переустановить помощника.
- **Лимит и разрядка** — на Intel ключ `BCLM` и `DisableInflow`; на Apple Silicon M1–M4 пауза через `CHTE`/`CH0B` и разрядка через `CHIE`/`CH0I`. На новейших M5 (`Mac17,2`) + macOS 27 Apple удалила SMC-ключи ограничения заряда (`BCLM`/`CHTE`/`CH0B` отсутствуют, `charge=none`), но `CHIE` для разрядки от сети и `F0md`/`F0Tg` для вентилятора работают.
- **Расписание.** `LimitPeriod` (в `ChargePolicy.swift`, покрыт тестами) — окно времени со своим лимитом; ночные окна переходят через полночь и относятся к дню начала. Активное окно (первое подходящее в списке) подменяет лимит в `BatteryController.effectiveCharge`; вне окон действует основной лимит `file.charge`. «Держать до отключения адаптера» — `LimitPeriod.keepUntilUnplugged` и `LimitPeriod.keptCharge` (покрыт тестами): после такого периода на адаптере набранный заряд не сбрасывается разрядкой до нового лимита (в `effectiveCharge` выключается авто-разрядка), но выше нового лимита не дозаряжается; период хранится в `file.heldPeriod`. Ручная смена основного лимита во время периода идёт через `LimitPrompt.change` → `BatteryController.changeMain(how:)`: изменить период, пропустить его до конца (`PeriodSkip`) или только основной лимит; команды из меню, «Быстрых команд» и Терминала пропускают период, разовые действия по расписанию — нет. Разовые действия — `ScheduledTask` / `TaskAction` в `Battery.swift`. Интерфейс и недельный календарь — `ScheduleView` и `WeekCalendar` в `BatteryViews.swift`.
- **Настройки** хранятся в `~/Library/Application Support/PandaFanControl/` (`presets.json`, `battery.json`). Декодирование терпимо к отсутствующим полям — новые поля добавляй со значением по умолчанию, чтобы старые файлы читались.
- **Автоматизация:** URL-схема `pandacontrol://…` и командная строка `PandaFanControl --battery …` (обработка в `Battery.swift`).

## Сборка и тесты

```bash
./build.sh                          # собирает PandaMacOSControl.app
open PandaMacOSControl.app
clang -Wall -Wextra -Werror -I Sources/Helper Tests/helper-tests.c -o .build/helper-tests && .build/helper-tests
swiftc Tests/charge-policy.swift Sources/App/ChargePolicy.swift -o .build/charge-policy-tests && .build/charge-policy-tests
swiftc Tests/system-monitor.swift Sources/App/SystemMonitor.swift -o .build/system-monitor-tests && .build/system-monitor-tests
swiftc Tests/fan-curve.swift Sources/App/FanCurve.swift -o .build/fan-curve-tests && .build/fan-curve-tests
clang -Wall -Wextra -Werror -I Sources/SMCReader/include -c Sources/SMCReader/SMCReader.c -o .build/SMCReader.o && swiftc -I Sources/SMCReader/include .build/SMCReader.o Tests/shared-target.swift Sources/App/FanCurve.swift Sources/App/Presets.swift Sources/App/Telemetry.swift -framework IOKit -o .build/shared-target-tests && .build/shared-target-tests
```

Нужны только Xcode Command Line Tools (Swift 5.9+), macOS 13+. Если помощник изменился, его нужно переустановить из приложения: значок «Помощник» вверху окна → «Переустановить помощника». Без помощника функции записи блокируются через `BatteryController.helperMissing` (баннер `HelperBanner`, панель `HelperPanel`).

## Примеры задач, с которыми ты можешь помочь

- Добавить новый раздел или карточку в окне (используй `PandaCard`).
- Изменить пороги защиты от перегрева, шаги калибровки, предупреждения о зарядке (`ChargePolicy.swift`, `SystemMonitor.swift`).
- Добавить датчик, переименовать датчики, поменять цвета температур (`Telemetry.swift`, `Palette`).
- Перевести интерфейс на другой язык (все строки — прямо в `.swift`-файлах).
- Добавить поддержку другой модели Intel Mac (осторожно, см. правило 2).
