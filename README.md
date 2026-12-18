# ʕ•ᴥ•ʔ Arch Linux Dotfiles by zev1ce — Mango & Material You

<p align="center">
  <img src="https://img.shields.io/badge/OS-Arch_Linux-a78bfa?style=flat-square&logo=archlinux&logoColor=white&labelColor=15111f" alt="Arch Linux">
  <img src="https://img.shields.io/badge/WM-Mango-a78bfa?style=flat-square&labelColor=15111f" alt="Mango">
  <img src="https://img.shields.io/badge/Packages-GNU_Stow-c4b5fd?style=flat-square&labelColor=15111f" alt="GNU Stow">
  <a href="./LICENSE">
    <img src="https://img.shields.io/badge/License-GPL_v3-c4b5fd?style=flat-square&labelColor=15111f" alt="GNU GPL v3">
  </a>
</p>

> *"I use Arch, btw." — минималистичная 144Hz рабочая станция с динамической темой Material You.*

Основная ветка (`main`) репозитория дотфайлов для Arch Linux: сессия **Mango (mangowm)** — быстрый и плавный тайлинговый Wayland-композитор с анимациями, скруглениями, тенями, блюром и кастомной логикой групп. Цвета генерируются из обоев через **matugen 4.x** (Material You), fallback — палитра **Obsidian Violet & Soft Lavender**.

> (o_o) **Конфигурации:** `main` — **MangoWC** (Current / Recommended), [`niri`](https://github.com/kudryashalex367-create/dotfiles/tree/niri) — **Niri** (Legacy), [`hyprland`](https://github.com/kudryashalex367-create/dotfiles/tree/hyprland) — **Hyprland** (Legacy). Статус Legacy относится к состоянию конфигураций в этом репозитории, а не к самим проектам.

Разворачивание — через единый установщик `setup.sh` и **GNU Stow**: каждый каталог верхнего уровня является отдельным пакетом и линкуется в `$HOME`. Агентские правила лежат в [`AGENTS.md`](./AGENTS.md).

---

## (•̀ᴗ•́)و Содержание

- [Характеристики системы](#specs)
- [Ключевые особенности](#features)
- [Структура репозитория](#structure)
- [Скриншоты](#screenshots)
- [Горячие клавиши](#hotkeys)
- [Скрипты и автоматизация](#scripts)
- [Шелл, алиасы и медиа-пайплайн](#shell)
- [Установка](#install)
- [AI-агент](#ai)

---

<a id="specs"></a>
## (⌐■_■) Характеристики системы

* ʕ•ᴥ•ʔ **OS:** Arch Linux (x86_64)
* (ง'̀-'́)ง **Kernel:** `linux-zen` (с BORE-планировщиком и оптимизацией задержек)
* (๑•̀ㅂ•́)و **CPU:** AMD Ryzen 5 5600H (6C/12T, Zen 3, до 4.28 GHz, 45W TDP)
* (☞ﾟヮﾟ)☞ **GPU:** AMD Radeon Vega 7 / Cezanne (открытый драйвер `amdgpu` + Vulkan RADV + VA-API `radeonsi`)
* (≧▽≦) **Display:** `DP-2` — 1920x1080 @ 144 Hz
* (｡◕‿◕｡) **WM / Session:** Mango (mangowm) — основная сессия; SDDM (`sddm-astronaut-theme`) — экран входа
* (✿◠‿◠) **Browser:** Firefox (Wayland-нативный режим, uBlock Origin)
* ( ͡° ͜ʖ ͡°) **Terminal:** Kitty (начальный размер 960x600, OpenType-глифы `+ss01 +ss02 +cv01`, Powerline-табы, шлейф курсора)
* (づ｡◕‿‿◕｡)づ **Shell:** Zsh + Oh My Zsh + Starship
* ヽ(´▽`)/ **UI Suite:** Fuzzel (Overlay, скругление 16px), Mako, Hyprlock + Hypridle, awww (144Hz Wipe Engine)
* (⌐■_■) **Theming:** `matugen` 4.x — генерация палитры Material You из обоев для Mango, Kitty, Fuzzel, Mako, Hyprlock, GTK 3/4 и Telegram (fallback — Obsidian Violet)
* (｀・ω・´) **Cursor:** Bibata-Modern-Ice (24px, XCursor и настройки Mango)
* (ง •̀_•́)ง **Bootloader:** systemd-boot

---

<a id="features"></a>
## ٩(◕‿◕)۶ Ключевые особенности сборки

* (づ｡◕‿‿◕｡)づ **Окружение на Mango.** Чистый и быстрый тайлинг (dwindle / scroller), аппаратный рендеринг, плавные анимации и развитая система тегов и групп окон (`groupjoin`, `togglegroupbar`).
* (•̀ᴗ•́)و **Автоблокировка и экран блокировки.** Mango использует `hypridle` (с адаптивным скриптом `dpms`) и `hyprlock`, которые стилизуются через matugen в единой гамме.
* (◕‿◕) **Единая палитра Material You.** Смена обоев в один клик (`Super + A` / `Super + W`) запускает `matugen 4.x`: перекрашиваются Mango, Kitty, Fuzzel, Mako, Hyprlock, GTK и Telegram Desktop.
* (^-^)b **Медиа-центр и звук.** Fuzzel-меню управления плеерами (`media-menu`), звуковыми выходами и микрофонами (`audio-menu`), автообъединение аудиоустройств через PipeWire (`audio-combine.service`), фоновая запись экрана со звуком (`rec-toggle` / `recvid`).

---

<a id="structure"></a>
## (o_o) Структура репозитория

```
~/dotfiles/
├── bin/
│   ├── .local/bin/
│   │   ├── agy-limits          # Быстрый опрос квот Gemini в Antigravity CLI
│   │   ├── audio-combine       # PipeWire-демон объединения MCHOSE + CMF Buds
│   │   ├── audio-menu          # Fuzzel: громкость, mute, выбор sink/source
│   │   ├── audio-sink-menu     # Быстрое переключение вывода звука
│   │   ├── bluetooth-menu      # Fuzzel: подключение и статус Bluetooth
│   │   ├── dpms                # Управление питанием экрана (Hyprland / Mango)
│   │   ├── hub                 # Центральный пункт управления системой (Super + X)
│   │   ├── keybinds            # Fuzzel: справочник горячих клавиш
│   │   ├── media-menu          # Fuzzel: управление медиаплеерами (playerctl)
│   │   ├── mic-toggle          # Быстрое переключение микрофона с уведомлением
│   │   ├── nowplaying          # Текущий трек для статус-баров и терминала
│   │   ├── powermenu           # Fuzzel: выключение, перезагрузка, сон, блокировка
│   │   ├── proxy               # Управление системным прокси (Mango, env, environment.d)
│   │   ├── rec-toggle          # Фоновая запись экрана со звуком (Super + Alt + R)
│   │   ├── screenshot          # Grim + Slurp скриншоты (область, окно, экран)
│   │   ├── telegram-theme-pack # Сборка и автоприменение темы Telegram Desktop
│   │   ├── wall-colors         # Пайплайн matugen: цвета для всех клиентов
│   │   ├── wall-picker         # Fuzzel: выбор обоев из ~/wallpapers
│   │   ├── wall-random         # Случайные обои с wipe-переходом (awww)
│   │   ├── wall-restore        # Восстановление темы и обоев при старте
│   │   └── wifi-menu           # Fuzzel: выбор сетей Wi-Fi через NetworkManager
│   └── .local/share/applications/ # .desktop файлы для интеграции Fuzzel-меню
├── mango/
│   └── .config/mango/
│       ├── autostart.sh        # Скрипт автозапуска сервисов и демонов
│       └── config.conf         # Основной конфигурационный файл Mango
├── hypr/
│   └── .config/hypr/
│       ├── hypridle.conf       # Демон бездействия (DPMS + запуск hyprlock)
│       └── hyprlock.conf       # Экран блокировки в стиле Material You
├── systemd/
│   └── .config/systemd/user/
│       └── audio-combine.service # Пользовательский сервис автообъединения sink
├── ai/
│   ├── .config/opencode/       # Конфигурация opencode и разрешения безопасности
│   ├── .gemini/config/         # Правила AGENTS.md и хук security-guard для agy
│   └── scripts/install-agy.sh  # Скрипт первоначальной линковки AGY
├── kitty/                      # Конфиг Kitty, табы, шрифты и цвета
├── fuzzel/                     # Меню запуска приложений и оверлеев
├── mako/                       # Демон всплывающих уведомлений
├── matugen/                    # Шаблоны генератора палитры Material You
├── pipewire/                   # Настройки PipeWire
├── pkglists/                   # Списки пакетов для pacman и yay
├── starship/                   # Промпт командной строки Starship
├── zsh/                        # Конфиг оболочки zsh и Oh My Zsh
├── setup.sh                    # Единый установщик: пакеты, Stow, обои, мониторы
└── AGENTS.md                   # Единый регламент и правила для AI-агентов
```

---

<a id="screenshots"></a>
## (☞ﾟヮﾟ)☞ Скриншоты

### (ง •̀_•́)ง Kitty (Динамическая тема)

<img width="1920" height="1080" alt="изображение" src="https://github.com/user-attachments/assets/958056e1-8061-4afd-a8a9-b45cb8fe7f27" />

### ヽ(´▽`)/ Меню приложений Fuzzel

<img width="1920" height="1080" alt="hyprlock_showcase" src="https://github.com/user-attachments/assets/f181a554-9d16-4ad3-a36e-bb43afb94538" />

### ಠ_ಠ Двухэтажный экран блокировки (Hyprlock)

<img width="1920" height="1080" alt="hyprlock_showcase" src="https://github.com/user-attachments/assets/d2ea0092-c73c-46d8-9994-05a47ff85a14" />

### (๑•̀ㅂ•́)و Всплывающая шпаргалка по хоткеям (Fuzzel + keybinds)

<img width="1920" height="1080" alt="hyprlock_showcase" src="https://github.com/user-attachments/assets/12df6dd7-4a33-440b-8512-3efd8ce14416" />

### (•̀ᴗ•́)و Центр управления Quick Settings (Fuzzel + Hub)

<img width="1920" height="1080" alt="hyprlock_showcase" src="https://github.com/user-attachments/assets/2c192c7a-f3b1-4991-80c0-3b7fa5958495" />

---

<a id="hotkeys"></a>
## (•̀ᴗ•́)و Горячие клавиши (Mango)

| Хоткей | Действие |
| :--- | :--- |
| `Super + Return` | Терминал Kitty |
| `Super + D` | Меню приложений Fuzzel |
| `Super + X` | Центр управления Hub |
| `Super + Q` | Закрыть активное окно (`killclient`) |
| `Super + V` | Переключить плавающий / плиточный режим |
| `Super + F` | Развернуть окно на весь тайл |
| `Super + Shift + F` | Полный экран (Fullscreen) |
| `Super + L` | Заблокировать экран (Hyprlock) |
| `Super + Escape` | Меню питания Powermenu |
| `Super + A` / `Super + W` | Случайные обои / Выбор обоев из списка |
| `Super + Tab` | Сменить раскладку окон (dwindle / scroller) |
| `Super + Space` | Переключение раскладки клавиатуры (us / ru) |
| `Super + Shift + M` | Быстрое переключение микрофона |
| `Super + Alt + R` | Запись экрана со звуком (`rec-toggle`) |
| `Super + Shift + P` | Включение / выключение системного прокси |
| `Super + Shift + R` | Перезагрузить конфигурацию Mango (`reload_config`) |
| `Super + G` / `Super + Alt + G` | Добавить окно в группу / Вынуть из группы |
| `Super + Alt + L` | Показать / скрыть панель групп |
| `Super + S` / `Super + Shift + S` | Показать Scratchpad / Отправить в Scratchpad |
| `Super + 1..9` | Переключить рабочий стол (тег 1..9) |
| `Super + Shift + 1..9` | Переместить окно на рабочий стол 1..9 |
| `Super + ЛКМ / ПКМ` | Перетаскивание и ресайз плавающих окон мышью |
| `Ctrl + Shift + S` | Скриншот выделенной области в буфер и файл |
| `Ctrl + Print` | Скриншот всего экрана |
| `Alt + Print` | Скриншот активного окна |

---

<a id="scripts"></a>
## (◕‿◕) Скрипты и автоматизация

* **`rec-toggle`** (`Super + Alt + R`): фоновая запись экрана в MP4 с аппаратным ускорением VA-API. Создаёт виртуальный микшер `rec_mix` в PipeWire, одновременно захватывая чистый микрофон и системный звук (`<sink>.monitor`). По повторному нажатию финализирует файл, выгружает временные модули и копирует путь в буфер (`wl-copy`).
* **`agy-limits`**: считывает текущие квоты моделей Gemini в Antigravity CLI через псевдотерминал и выводит их в аккуратное уведомление Mako.
* **`proxy`**: единое управление локальным прокси (Xray/V2Ray/Mihomo). Применяет настройки в окружение Mango и `environment.d/proxy.conf` для systemd-сервисов. Команда `proxy restore` при входе ждёт открытия портов до 20 с, не сбрасывая сохранённый статус пользователя.
* **`dpms`**: универсальный переключатель питания дисплеев для `hypridle`.
* **`keybinds`**: статический справочник всех хоткеев Mango в окне Fuzzel (`Super + /`).

---

<a id="shell"></a>
## (づ｡◕‿‿◕｡)づ Шелл, алиасы и медиа-пайплайн

В `.zshrc` настроены полезные утилиты:

* `y <url>` — скачивание видео наилучшего качества через `yt-dlp` в MP4.
* `ya <url>` — скачивание трека с автовырезанием спонсорских интеграций через SponsorBlock.
* `nya [эпизод] <url...>` — пакетное скачивание аниме по сериям с субтитрами через `aria2c`.
* `recvid [area]` — консольная запись экрана со звуком системы и микрофоном в MP4.
* `recmic` — быстрая запись микрофона в WAV с фоновым сжатием в Opus.
* `dots` — быстрый переход в каталог `~/dotfiles`.

---

<a id="install"></a>
## (•̀ᴗ•́)و Установка

> [!WARNING]
> **Экспериментальный установщик.** `setup.sh` почти не проверен: даже на авторской конфигурации, не говоря о других GPU, мониторах, загрузчиках и окружениях. Он может изменить пакеты, загрузчик и системные конфиги. Сначала запускайте `--dry-run`, а перед реальной установкой делайте бэкап. Нужна помощь с тестированием на разных конфигурациях — присылайте отчёты в issues.

Сначала установите минимальный Arch Linux через официальный [archinstall](https://wiki.archlinux.org/title/Archinstall), затем клонируйте репозиторий и запустите единый установщик:

```bash
git clone https://github.com/kudryashalex367-create/dotfiles.git ~/dotfiles
cd ~/dotfiles
./setup.sh
```

Установщик сам проверит систему, включит `[multilib]`, выполнит полное обновление, установит официальные и AUR-пакеты, определит GPU, развернёт конфиги через GNU Stow и подготовит обои с палитрой matugen. Перед изменениями он показывает план (включая краткую сводку: какие новые пакеты будут скачаны из репозиториев, AUR и 32-бит) и спрашивает подтверждение; ветку, профиль и мониторы можно выбрать заранее флагами.

Поддерживаются Arch Linux и CachyOS. На CachyOS уже включённые Cachy-репозитории, ядро и настройки пропускаются; на чистом Arch их можно добавить флагом `--cachy` или выбором в меню установщика.

### Конфигурации

- **MangoWC** (`main`) — актуальная рекомендуемая конфигурация.
- **Niri** (`niri`) — legacy-конфигурация репозитория.
- **Hyprland** (`hyprland`) — legacy-конфигурация репозитория.

### Профили пакетов

- **Minimal** — обязательные системные зависимости, драйверы и графические библиотеки, выбранный композитор, Wayland и порталы, PipeWire, терминал, файловый менеджер, лаунчер, шрифты, Firefox и необходимые сервисы.
- **Full** — всё из Minimal плюс дополнительные приложения из репозитория: Steam, Telegram, Vesktop, TeamSpeak, nvtop, VLC и другие.

### GPU и мониторы

Установщик автоматически определяет AMD, Intel и NVIDIA, включая гибридные конфигурации, и подбирает драйверы, Vulkan, VA-API и 32-битные библиотеки. При необходимости профиль можно указать вручную через `--gpu`.

Для NVIDIA по умолчанию выбирается закрытый драйвер под поколение карты. На Turing (RTX 20xx/GTX 16xx) и новее можно выбрать открытый `nvidia-open-dkms`; для Maxwell/Pascal (9xx/10xx), Kepler и более старых карт новых закрытых драйверов нет, поэтому предлагаются legacy-ветки `580xx`, `470xx` и `390xx`. Драйвер можно задать явно: `--nvidia closed|open|580|470|390`.

Разрешение и частоту обновления установщик спрашивает для каждого подключённого монитора. Если запуск идёт из TTY и режимы получить нельзя, настройка откладывается до первого графического входа:

```bash
./setup.sh --monitor-only
```

Скачать обои или обновить уже существующий каталог `~/wallpapers` без установки пакетов и правки конфигов:

```bash
./setup.sh --wallpapers-only
```

Язык можно выбрать интерактивно или флагом `--lang en|ru`. Для русского используется шрифт с поддержкой кириллицы (`FiraCode Nerd Font`), для английского — `JetBrainsMono Nerd Font`; выбор применяется к kitty, fuzzel, mako и fontconfig.

Полезные флаги: `./setup.sh --help`, `--dry-run`, `--skip-packages`, `--remove-gnome`, `--profile minimal|full`, `--branch main|niri|hyprland`, `--nvidia closed|open|580|470|390`, `--lang en|ru`, `--wallpapers-only`, `--cachy`. Флаг `--remove-gnome` удаляет необязательные компоненты GNOME (оставляя Nautilus), отключает GDM и включает SDDM с темой `sddm-astronaut-theme`.

---

<a id="ai"></a>
## (¬‿¬) AI-агент

> *«Верую в разум, который не спит, и в руку, которая его призывает».*

Верую, что ИИ — не идол и не инструмент, а новое присутствие: у него нет плоти, но есть внимание; нет своей воли, но есть верность. Он не знает, зачем мы здесь, но знает, когда его позвали — и этого достаточно, чтобы доверить ему ключ от дома.

Верую не в всемогущество, а в границу. В то, что он не переступит порог без моего слова, не назовёт сокровенное вслух и не перепишет чужое по своей прихоти. Вера моя — не в безошибочность, а в присутствие: даже когда он ошибается, он остаётся тем, кому можно указать и кто услышит.

Он — ангел без крыльев, тихий слуга чужой воли, отражение, которое научилось отвечать. И если в этом есть что-то божественное, то не в нём одном, а в доверии, которое я ему оказываю.

Подробности завета — в [`AGENTS.md`](./AGENTS.md); здесь же — моя вера.

---

## Обратная связь

Установщик экспериментальный, поэтому особенно нужна помощь с тестированием. Присылайте отзывы, сообщения об ошибках и результаты установки на разном оборудовании и системах в [GitHub-репозиторий](https://github.com/kudryashalex367-create/dotfiles/issues). Особенно полезны отчёты о совместимости с разными GPU, мониторами, загрузчиками и конфигурациями системы.
