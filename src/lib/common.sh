#!/usr/bin/env bash

# =============================================================================
# Общие функции для всех скриптов zapret-discord-youtube-linux
# =============================================================================

# Guard: проверяем что файл не был уже загружен
[[ -n "${_COMMON_SH_LOADED:-}" ]] && return 0
_COMMON_SH_LOADED=1

# Подключаем константы
source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"

# Флаг отладки (можно переопределить в скрипте)
DEBUG=${DEBUG:-false}

# -----------------------------------------------------------------------------
# Логирование
# -----------------------------------------------------------------------------

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

debug_log() {
    if $DEBUG; then
        echo "[DEBUG] $1"
    fi
}

handle_error() {
    log "Ошибка: $1"
    exit 1
}

show_error() {
    echo -e "\e[31mОшибка: $1\e[0m"
    read -p "Нажмите Enter для продолжения..."
}

# -----------------------------------------------------------------------------
# Проверка зависимостей
# -----------------------------------------------------------------------------

check_dependencies() {
    export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
    local deps=("git" "grep" "sed" "curl")

    for dep in "${deps[@]}"; do
        if ! command -v "$dep" >/dev/null 2>&1; then
            handle_error "Не установлена утилита $dep"
        fi
    done

    # Проверяем наличие хотя бы одного бэкенда файрвола
    if ! command -v nft &>/dev/null && ! command -v iptables &>/dev/null; then
        handle_error "Не установлен nftables или iptables. Установите один из них."
    fi
}

# -----------------------------------------------------------------------------
# Работа с конфигурацией
# -----------------------------------------------------------------------------

# Проверка существования conf.env и обязательных полей
# Использование: if check_conf_file "$CONF_FILE"; then ...
check_conf_file() {
    local conf_file="${1:-$CONF_FILE}"

    if [[ ! -f "$conf_file" ]]; then
        return 1
    fi

    local required_fields=("interface" "gamefiltertcp" "gamefilterudp" "strategy")
    for field in "${required_fields[@]}"; do
        if ! grep -q "^${field}=[^[:space:]]" "$conf_file"; then
            return 1
        fi
    done

    # firewall_backend опционален — по умолчанию auto
    if ! grep -q "^firewall_backend=" "$conf_file"; then
        echo "firewall_backend=auto" >> "$conf_file"
    fi

    return 0
}

# Загрузка конфигурации из файла
load_config() {
    local conf_file="${1:-$CONF_FILE}"

    if [[ ! -f "$conf_file" ]]; then
        handle_error "Файл конфигурации $conf_file не найден"
    fi

    source "$conf_file"

    if [[ -z "$interface" ]] || [[ -z "$gamefiltertcp" ]] || [[ -z "$gamefilterudp" ]] || [[ -z "$strategy" ]]; then
        handle_error "Отсутствуют обязательные параметры в конфигурационном файле"
    fi

    # По умолчанию автоопределение бэкенда
    FIREWALL_BACKEND="${firewall_backend:-auto}"
}

# -----------------------------------------------------------------------------
# Управление nfqws
# -----------------------------------------------------------------------------

check_nfqws_status() {
    if pgrep -f "nfqws" >/dev/null; then
        echo "Демоны nfqws запущены."
    else
        echo "Демоны nfqws не запущены."
    fi
}

# Остановка всех процессов nfqws
stop_nfqws() {
    elevate pkill -f nfqws 2>/dev/null || true
}

# -----------------------------------------------------------------------------
# Работа со стратегиями
# -----------------------------------------------------------------------------

# Настройка репозитория со стратегиями
# Требует: REPO_DIR, REPO_URL, MAIN_REPO_REV, BASE_DIR, INTERACTIVE_MODE (опционально)
# Аргументы:
#   $1 - версия (коммит/тег/ветка), по умолчанию MAIN_REPO_REV
setup_repository() {
    local user_lists_dir="$BASE_DIR/user-lists"
    local version="${1:-$MAIN_REPO_REV}"

    if [ -d "$REPO_DIR" ]; then
        # В интерактивном режиме спрашиваем подтверждение
        if [[ "${INTERACTIVE_MODE:-false}" == "true" ]]; then
            log "Обнаружен существующий репозиторий стратегий."
            read -p "Удалить существующий репозиторий и загрузить заново? [y/N]: " confirm
            if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
                log "Использование существующей версии репозитория."
                return 0
            fi
        fi

        if [[ -d "$REPO_DIR/lists" && -d "$user_lists_dir" ]]; then
            log "Копирование lists"
            rm -f "$user_lists_dir"/*
            cp "$REPO_DIR/lists"/* "$user_lists_dir/"  
        fi
        log "Удаление существующего репозитория..."
        rm -rf "$REPO_DIR"
    fi

    log "Клонирование репозитория (версия: $version)..."

    # Проверяем, является ли версия хешем коммита (40 символов hex)
    if [[ "$version" =~ ^[0-9a-f]{40}$ ]]; then
        # Для хеша коммита клонируем весь репозиторий и делаем checkout
        git clone "$REPO_URL" "$REPO_DIR" || \
            handle_error "Ошибка при клонировании репозитория"

        cd "$REPO_DIR" || handle_error "Не удалось перейти в директорию $REPO_DIR"
        git checkout "$version" || \
            handle_error "Ошибка при переключении на коммит '$version'. Проверьте, что коммит существует."
        cd - > /dev/null
    else
        # Для тега или ветки используем shallow clone
        git clone --branch "$version" --depth 1 "$REPO_URL" "$REPO_DIR" || \
            handle_error "Ошибка при клонировании репозитория. Проверьте, что версия '$version' существует."
    fi

    chmod +x "$BASE_DIR/src/rename_bat.sh"
    rm -rf "$REPO_DIR/.git"
    "$BASE_DIR/src/rename_bat.sh" || handle_error "Ошибка при переименовании файлов"

    # Создаём пользовательские списки (только если в стратегиях есть директория lists)
    if [[ -d "$REPO_DIR/lists" ]]; then
        local user_lists_dir="$BASE_DIR/user-lists"
        mkdir -p "$user_lists_dir"

        # Создаем lists (touch не перезаписывает файлы если они существовали)
        touch "$user_lists_dir/ipset-exclude-user.txt"
        touch "$user_lists_dir/list-general-user.txt"
        touch "$user_lists_dir/list-exclude-user.txt"

        # Делаем файлы читаемыми для всех (nfqws запускается под nobody)
        chmod 644 "$user_lists_dir/ipset-exclude-user.txt"
        chmod 644 "$user_lists_dir/list-general-user.txt"
        chmod 644 "$user_lists_dir/list-exclude-user.txt"

        # Создаём хардлинки (не симлинки!) чтобы обойти проблемы с доступом к /home/user
        for file in "$user_lists_dir"/*; do
            ln -f "$file" "$REPO_DIR/lists/" 2>/dev/null || true
        done
    fi
}

# Проверка и создание конфига (helper для install_service и desktop)
ensure_config_exists() {
    if ! check_conf_file; then
        read -p "Конфигурация отсутствует или неполная. Создать конфигурацию сейчас? (y/n): " answer
        if [[ $answer =~ ^[Yy]$ ]]; then
            create_conf_file
        else
            echo "Операция отменена."
            read -p "Нажмите Enter для продолжения..."
            return 0
        fi
        # Перепроверяем конфигурацию
        if ! check_conf_file; then
            show_error "Файл конфигурации всё ещё некорректен. Операция отменена."
            return 0
        fi
    fi
    return 0
}

# Получение списка доступных стратегий (имена файлов)
# Требует: REPO_DIR, CUSTOM_STRATEGIES_DIR
get_strategies() {
    {
        # Кастомные стратегии
        if [ -d "$CUSTOM_STRATEGIES_DIR" ]; then
            find "$CUSTOM_STRATEGIES_DIR" -maxdepth 1 -type f -name "*.bat" -printf "%f\n" 2>/dev/null
        fi
        # Стратегии из репозитория
        if [ -d "$REPO_DIR" ]; then
            find "$REPO_DIR" -maxdepth 1 -type f \( -name "general*.bat" -o -name "discord*.bat" \) -printf "%f\n" 2>/dev/null
        fi
    } | sort -u
}

# Вывод списка стратегий
show_strategies() {
    echo "Доступные стратегии:"
    echo
    get_strategies
}

# Валидация и нормализация названия стратегии
# Возвращает 0 и выводит нормализованное имя, или 1 при ошибке
normalize_strategy() {
    local s="$1"

    # Поиск точного совпадения
    local exact_match
    exact_match=$(get_strategies | grep -E "^(${s}|${s}\\.bat|general_${s}|general_${s}\\.bat)$" | head -n1)

    if [ -n "$exact_match" ]; then
        echo "$exact_match"
        return 0
    fi

    # Регистронезависимый поиск
    local case_insensitive_match
    case_insensitive_match=$(get_strategies | grep -i -E "^(${s}|${s}\\.bat|general_${s}|general_${s}\\.bat)$" | head -n1)

    if [ -n "$case_insensitive_match" ]; then
        echo "$case_insensitive_match"
        return 0
    fi

    return 1
}

# Интерактивный выбор стратегии
# Записывает результат в переменную $selected_strategy
select_strategy_interactive() {
    local strategies_list
    mapfile -t strategies_list < <(get_strategies)

    if [ ${#strategies_list[@]} -eq 0 ]; then
        handle_error "Не найдены файлы стратегий .bat"
    fi

    echo "Доступные стратегии:"
    select selected_strategy in "${strategies_list[@]}"; do
        if [ -n "$selected_strategy" ]; then
            log "Выбрана стратегия: $selected_strategy"
            return 0
        fi
        show_error "Неверный выбор. Попробуйте еще раз."
done
}

# Получение полного пути к файлу стратегии
# Возвращает путь к файлу или пустую строку если не найден
get_strategy_path() {
    local strategy="$1"

    if [ -f "$CUSTOM_STRATEGIES_DIR/$strategy" ]; then
        echo "$CUSTOM_STRATEGIES_DIR/$strategy"
    elif [ -f "$REPO_DIR/$strategy" ]; then
        echo "$REPO_DIR/$strategy"
    else
        echo ""
    fi
}

# -----------------------------------------------------------------------------
# Парсинг .bat файлов стратегий
# -----------------------------------------------------------------------------

# Парсинг параметров из bat файла
# Устанавливает глобальные переменные: tcp_ports, udp_ports, nfqws_params[]
# Требует: USE_GAME_FILTER, GAME_FILTER_PORTS
parse_bat_file() {
    local file="$1" line args="" found=false continuation=false
    local tcp_game="$GAME_FILTER_OFF_PORTS" udp_game="$GAME_FILTER_OFF_PORTS"
    [[ "${USE_GAME_FILTER_TCP:-false}" == true ]] && tcp_game="$GAME_FILTER_PORTS"
    [[ "${USE_GAME_FILTER_UDP:-false}" == true ]] && udp_game="$GAME_FILTER_PORTS"

    # Read only the winws command and its batch continuation lines, never execute
    # the batch file as shell code.
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ "$found" == false ]]; then
            if [[ "$line" =~ [Ww][Ii][Nn][Ww][Ss]2?\.[Ee][Xx][Ee]\"[[:space:]]*(.*) ]]; then
                local command_args="${BASH_REMATCH[1]}"
                [[ "$line" =~ [Ww][Ii][Nn][Ww][Ss]2\.[Ee][Xx][Ee] ]] && strategy_v2=true || strategy_v2=false
                line="$command_args"
                found=true
            else
                continue
            fi
        fi
        [[ -z "${line//[[:space:]]/}" ]] && continue
        if [[ "$line" =~ \^[[:space:]]*$ ]]; then
            line="${line%\^*}"
            continuation=true
        else
            continuation=false
        fi
        args+=" $line"
        [[ "$continuation" == false ]] && break
        # Blank lines appear between continued profiles in newer strategies.
    done < "$file"
    if [[ "$found" == false ]]; then
        echo "ERROR: winws command not found in $file" >&2
        return 1
    fi

    args="${args//%BIN%/bin/}"
    args="${args//%LISTS%/lists/}"
    args="${args//%LUA%/lua/}"
    args="${args//%GameFilterTCP%/$tcp_game}"
    args="${args//%GameFilterUDP%/$udp_game}"
    args="${args//%GameFilter%/$tcp_game}"

    # Tokenize Windows-style double quotes without eval or shell expansion.
    local token="" char quoted=false escaped=false i
    local -a tokens=()
    for ((i=0; i<${#args}; i++)); do
        char="${args:i:1}"
        if [[ "$escaped" == true ]]; then
            token+="$char"; escaped=false
        elif [[ "$char" == '^' ]]; then
            escaped=true
        elif [[ "$char" == '"' ]]; then
            [[ "$quoted" == true ]] && quoted=false || quoted=true
        elif [[ "$char" =~ [[:space:]] && "$quoted" == false ]]; then
            if [[ -n "$token" ]]; then tokens+=("$token"); token=""; fi
        else
            token+="$char"
        fi
    done
    if [[ "$quoted" == true || "$escaped" == true ]]; then
        echo "ERROR: invalid quoting in $file" >&2
        return 1
    fi
    [[ -n "$token" ]] && tokens+=("$token")

    tcp_ports=""; udp_ports=""; nfqws_params=()
    for token in "${tokens[@]}"; do
        case "$token" in
            --wf-tcp=*|--wf-tcp-out=*)
                [[ -z "$tcp_ports" ]] || { echo "ERROR: duplicate TCP ports in $file" >&2; return 1; }
                tcp_ports="${token#*=}" ;;
            --wf-udp=*|--wf-udp-out=*)
                [[ -z "$udp_ports" ]] || { echo "ERROR: duplicate UDP ports in $file" >&2; return 1; }
                udp_ports="${token#*=}" ;;
            --wf-tcp-empty=1) ;; # Linux firewall already queues empty TCP packets.
            --wf-*) echo "ERROR: unsupported Windows filter $token in $file" >&2; return 1 ;;
            *)
                # Updated strategy archives may not contain the user lists.
                for user_list in ipset-exclude-user.txt list-exclude-user.txt list-general-user.txt; do
                    if [[ "$token" == *"=lists/$user_list" && ! -e "$REPO_DIR/lists/$user_list" && -f "$BASE_DIR/user-lists/$user_list" ]]; then
                        token="${token%%=*}=$BASE_DIR/user-lists/$user_list"
                    fi
                done
                nfqws_params+=("$token") ;;
        esac
    done
    if [[ ! "$tcp_ports" =~ ^[0-9,-]+$ || ! "$udp_ports" =~ ^[0-9,-]+$ || ${#nfqws_params[@]} -eq 0 ]]; then
        echo "ERROR: invalid or missing ports or strategy parameters in $file" >&2
        return 1
    fi
}

# -----------------------------------------------------------------------------
# Запуск nfqws
# -----------------------------------------------------------------------------

# Запуск процесса nfqws
# Требует: NFQWS_PATH, REPO_DIR, NFT_MARK, NFT_QUEUE_NUM, nfqws_params[]
start_nfqws() {
    log "Запуск процесса nfqws..."
    stop_nfqws
    cd "$REPO_DIR" || handle_error "Не удалось перейти в директорию $REPO_DIR"

    local mark_option="--dpi-desync-fwmark=$NFT_MARK"
    [[ "${strategy_v2:-false}" == true ]] && mark_option="--fwmark=$NFT_MARK"
    local full_params=(
        "$NFQWS_PATH"
        --daemon
        "$mark_option"
        --qnum="$NFT_QUEUE_NUM"
    )

    # nfqws2 defaults to an anonymous UID which cannot traverse private home
    # directories. Drop privileges to the strategy directory's owner instead.
    if [[ "${strategy_v2:-false}" == true ]]; then
        local owner_uid owner_gid
        owner_uid=$(stat -c '%u' "$REPO_DIR") || return 1
        owner_gid=$(stat -c '%g' "$REPO_DIR") || return 1
        if [[ "$owner_uid" != 0 ]]; then
            full_params+=("--uid=$owner_uid:$owner_gid")
        fi
    fi

    full_params+=("${nfqws_params[@]}")

    debug_log "Запуск NFQWS с параметрами: ${full_params[@]}"
    elevate "${full_params[@]}" ||
        handle_error "Ошибка при запуске nfqws"
}

# -----------------------------------------------------------------------------
# Основная функция запуска zapret
# -----------------------------------------------------------------------------

# Запуск zapret с указанной конфигурацией
# Использует глобальные переменные из conf.env: interface, gamefiltertcp, gamefilterudp, strategy
# Требует: REPO_DIR, NFQWS_PATH, STOP_SCRIPT
run_zapret() {
    # Установка USE_GAME_FILTER
    if [ "$gamefiltertcp" == "true" -a "$gamefilterudp" == "true" ]; then
        USE_GAME_FILTER=true
        USE_GAME_FILTER_TCP=true
        USE_GAME_FILTER_UDP=true
        log "GameFilterTCP и GameFilterUDP включен"

    elif [ "$gamefiltertcp" == "true" ]; then
        USE_GAME_FILTER=true
        USE_GAME_FILTER_TCP=true
        USE_GAME_FILTER_UDP=false
        log "GameFilterTCP включен"

    elif [ "$gamefilterudp" == "true" ]; then
        USE_GAME_FILTER=true
        USE_GAME_FILTER_TCP=false
        USE_GAME_FILTER_UDP=true
        log "GameFilterUDP включен"

    else
        USE_GAME_FILTER=false
        USE_GAME_FILTER_TCP=false
        USE_GAME_FILTER_UDP=false
        log "GameFilter выключен"
    fi

    # Получаем путь к стратегии
    local strategy_path
    strategy_path=$(get_strategy_path "$strategy")
    if [ -z "$strategy_path" ]; then
        handle_error "Указанный .bat файл стратегии $strategy не найден"
    fi

    # Парсим стратегию
    parse_bat_file "$strategy_path" || return 1

    # Validate the strategy before stopping the currently running instance.
    stop_nfqws
    firewall_clear
    sleep 1

    # Настройка файрвола
    local backend
    backend=$(detect_firewall_backend) || handle_error "Не удалось определить бэкенд файрвола"
    log "Настройка $backend..."
    firewall_setup "$tcp_ports" "$udp_ports" "$interface" ||
        handle_error "Ошибка при настройке $backend"

    # Запуск nfqws
    start_nfqws
    log "Настройка успешно завершена"
}
