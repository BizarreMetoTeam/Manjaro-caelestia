# Manjaro-caelestia

Легкий перехід з **Manjaro** (KDE / Xfce / GNOME) на **Hyprland** з оболонкою
[**Caelestia**](https://github.com/caelestia-dots/shell) — одним скриптом з меню.

Ваше поточне DE **не видаляється**: після встановлення в меню входу з'явиться
сесія «Hyprland», і можна перемикатися між ними. Будь-що можна відкотити.

## Швидкий старт

```sh
git clone https://github.com/BizarreMetoTeam/Manjaro-caelestia.git
cd Manjaro-caelestia
./install.sh
```

Або одним рядком:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/BizarreMetoTeam/Manjaro-caelestia/main/install.sh)
```

> Запускайте від звичайного користувача (не `sudo`), з терміналу у вашому поточному DE.
> Потрібно ~8 ГБ вільного місця та 10–40 хв.

## Що робить скрипт

1. **Перевіряє систему** — Manjaro, x86_64, інтернет, місце на диску, чи не зайнятий pacman.
2. **Показує, що знайшов** — гілку Manjaro, GPU, дисплей-менеджер, аудіо, версію Hyprland у репозиторії.
3. **Меню з опціями** (типові значення підібрані під вашу систему):

| Опція | Коли пропонується | Що робить |
|---|---|---|
| Резервна копія | завжди | пакує всі конфіги, які перезапише Caelestia, у `~/manjaro-caelestia-backup/<дата>/` |
| Гілка unstable | якщо ви не на unstable | `pacman-mirrors --set-branch unstable`; **увімкнено автоматично**, якщо Hyprland у вашій гілці < 0.55 |
| PipeWire | якщо стоїть PulseAudio | ставить `manjaro-pipewire` замість PulseAudio |
| NVIDIA | якщо є карта NVIDIA | драйвер через `mhwd` (якщо nouveau), `nvidia_drm modeset=1`, змінні середовища для Wayland |
| greetd + tuigreet | якщо немає дисплей-менеджера | ставить і налаштовує екран входу |
| Розкладки | завжди | напр. `us,ua`, перемикання Super+Space (або на ваш вибір) |
| Шпалери | завжди | копіює шпалери Manjaro в `~/Pictures/Wallpapers` |
| fish | вимкнено | робить fish оболонкою за замовчуванням |
| **Повний перехід** | якщо стоїть KDE / Xfce / GNOME | вимкнено; після успішної перевірки видаляє старе DE (див. нижче) |

4. Повне оновлення системи → AUR-помічник (`paru`/`yay`) → `caelestia-cli` →
   офіційний інсталятор **`caelestia install`** (у ньому можна обрати компоненти).
5. Ваші налаштування (розкладки, NVIDIA) записуються окремим блоком у
   `~/.config/caelestia/hypr-user.lua` — оновлення Caelestia їх не зачіпають.

Усе логується в `~/.local/state/manjaro-caelestia/`.

## Команди

```sh
./install.sh            # встановлення
./install.sh update     # оновити систему + dotfiles (caelestia update) і перевірити, що shell живий
./install.sh fix        # перезібрати quickshell / caelestia-shell після оновлення Qt
./install.sh doctor     # діагностика: версії, сесії, NVIDIA, зламані бібліотеки
./install.sh purge-de   # повний перехід: видалити KDE / Xfce / GNOME
./install.sh rollback   # повернути конфіги, greetd → старий DM, оболонку, гілку
```

Прапорці: `--text` (без псевдографічного меню), `--dry-run` (лише показати команди).

## Чому саме так (особливості Manjaro)

- **Lua-конфіг.** Caelestia перейшла на `hyprland.lua`, а його розуміє лише Hyprland **≥ 0.55**.
  Гілка stable Manjaro може відставати — тоді скрипт пропонує unstable (вона майже ідентична Arch).
- **Quickshell з AUR** збирається під конкретну версію Qt. Коли Manjaro оновлює Qt,
  панель може зникнути — `./install.sh update` це помічає, а `./install.sh fix` перезбирає.
- **Не змішуйте Pamac і paru** під час встановлення; закрийте Pamac.
- Свої зміни Hyprland робіть **тільки** в `~/.config/caelestia/hypr-user.lua` і `hypr-vars.lua`,
  а не в `~/.config/hypr/` — інакше оновлення конфліктуватимуть.

## Після встановлення

Перезавантажтесь, на екрані входу оберіть **Hyprland**.

| Клавіші | Дія |
|---|---|
| `Super` | лаунчер |
| `Super + T` | термінал (foot) |
| `Super + W` / `Super + E` | браузер / файли |
| `Super + Q` | закрити вікно |
| `Super + 1…0` | робочі столи |
| `Ctrl + Alt + Del` | меню сесії |
| `Super + L` | блокування |

Шпалери: введіть `>wallpaper` у лаунчері. Аватар: `~/.face`.
Повний список клавіш — у [README Caelestia](https://github.com/caelestia-dots/caelestia#default-keybinds).

## Повний перехід (видалення KDE)

Рекомендований порядок: спершу встановити Caelestia **поруч** із KDE, зайти в сесію Hyprland,
переконатися, що все працює, і вже тоді:

```sh
./install.sh purge-de
```

Що відбувається:

- спочатку перевіряється, що Hyprland ≥ 0.55, Caelestia і сесія Hyprland на місці — інакше нічого не видаляється;
- визначається DE (KDE Plasma, Xfce або GNOME) і складається список його пакетів;
  окремо питає, чи видаляти програми (Dolphin, Konsole, Kate, Okular…);
- **пакети, від яких залежить щось поза списком** (Caelestia, ваші програми, NetworkManager, PipeWire, Thunar…), автоматично лишаються;
- якщо видаляється екран входу (SDDM / LightDM / GDM), спершу ставиться greetd з Hyprland;
- показується повний список і просить підтвердження двічі (скрипт і pacman), потім — прибирання осиротілих пакетів;
- файли й налаштування в домашній теці не чіпаються.

Список видалених пакетів зберігається в `~/.local/state/manjaro-caelestia/`, і `./install.sh rollback`
може перевстановити DE та повернути старий екран входу.

## Відкат

```sh
./install.sh rollback
```

Поточні конфіги переносяться (не видаляються) в `~/.cache/manjaro-caelestia-removed-<дата>`,
відновлюється резервна копія, за бажанням — перевстановлюється видалене KDE/Xfce/GNOME,
видаляються пакети Caelestia, вимикається greetd (з поверненням SDDM тощо)
та повертається попередня гілка Manjaro.

## Подяки

- [caelestia-dots](https://github.com/caelestia-dots) — shell, dotfiles і CLI
- [Hyprland](https://hypr.land), [Quickshell](https://quickshell.outfoxxed.me)
