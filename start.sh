#!/bin/bash

echo -e '# ## ## ## ## ## ## ## ## ## ## ## ## #'
echo -e '#      ROX.Solutions StartScript      #'
echo -e '# ## ## ## ## ## ## ## ## ## ## ## ## #'
echo -e
date

export LC_ALL=C

cancel() {
  echo -e "\n Выполнение скрипта остановлено..."
  exit 1
}
trap cancel SIGINT

init() {
  if [ -f /etc/os-release ]; then
    . /etc/os-release
    case "$ID" in
      centos|rhel|rocky|almalinux) RELEASE="centos" ;;
      debian) RELEASE="debian" ;;
      ubuntu) RELEASE="ubuntu" ;;
    esac
  fi
}

while getopts 'ah' flag; do
  case "${flag}" in
  a) AUTO="True" ;;
  h) HELP="True" ;;
  *) exit 1 ;;
  esac
done

if [[ -n $HELP ]]; then
  echo -e "\nUsage: ./start [-ah]"
  echo -e "       curl -sL rx-doc.ru/start | sudo bash"
  echo -e "       curl -sL rx-doc.ru/start | sudo bash -s -- -a\n"
  echo -e "Flags:"
  echo -e "       -a : run setup script automatically"
  echo -e "       -h : prints this lovely message, then exits"
  exit 0
fi

if [[ $EUID -ne 0 ]]; then
  echo "This script must be run as root"
  exit 1
fi

init

echo -e 'Updating system...'
if [[ "$RELEASE" == "centos" ]]; then
  yum -y -q update
else
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y -qq && apt-get upgrade -y -qq
fi

echo -e
INSTALL_BASIC_PACKAGES="Y"
DISABLE_ROOT="N"
DISABLE_PASSWORD_AUTH="N"
CHANGE_SSH_PORT="N"
INSTALL_DOCKER="N"
INSTALL_DOCKER_COMPOSE="N"
TIMEZONE="Europe/Moscow"
USERNAME="${SUDO_USER:-}"
ADD_NEW_USER="N"

if [ -z "$AUTO" ]; then
  read < /dev/tty -p 'Enter your TIMEZONE [Empty for Europe/Moscow]: ' INPUT_TZ
  TIMEZONE=${INPUT_TZ:-Europe/Moscow}

  read < /dev/tty -p 'Установить базовые программы? [Y/n]: ' INPUT_PKG
  INSTALL_BASIC_PACKAGES=${INPUT_PKG:-Y}

  read < /dev/tty -p 'Add Sudo User? [y/N]: ' ADD_NEW_USER
  read < /dev/tty -p 'Disable Root Login? [y/N]: ' DISABLE_ROOT
  read < /dev/tty -p 'Disable Password Authentication? [y/N]: ' DISABLE_PASSWORD_AUTH
  read < /dev/tty -p 'Change default SSH port? [y/N]: ' CHANGE_SSH_PORT
  read < /dev/tty -p 'Install Docker? [y/N]: ' INSTALL_DOCKER
  read < /dev/tty -p 'Install Docker Compose? [y/N]: ' INSTALL_DOCKER_COMPOSE
fi

if [[ "$INSTALL_BASIC_PACKAGES" =~ ^([yY][eE][sS]|[yY])$ ]]; then
  basicPack='sudo htop wget curl tmux git autojump mc'
  echo -e "\nInstalling Basic Packages: $basicPack"
  if [[ "$RELEASE" == "centos" ]]; then
    yum -y -q install $basicPack
  else
    apt-get -y -qq install $basicPack
  fi
fi

if [[ -n "$TIMEZONE" ]]; then
  echo -e "\nSetting Timezone to $TIMEZONE..."
  timedatectl set-timezone "$TIMEZONE"
fi

if [[ "$ADD_NEW_USER" =~ ^([yY][eE][sS]|[yY])$ ]]; then
  echo -e "\nSetting sudo user..."
  read < /dev/tty -rp 'Username: ' USERNAME
  echo -n 'Password: '
  read < /dev/tty -rs password
  echo

  if [[ "$RELEASE" == "centos" ]]; then
    useradd -m -s /bin/bash "$USERNAME"
    usermod -aG wheel "$USERNAME"
  else
    adduser --disabled-password --gecos "" "$USERNAME"
    usermod -aG sudo "$USERNAME"
  fi
  echo "$USERNAME:$password" | chpasswd

  # Настройка беспарольного sudo с правильными правами
  echo "$USERNAME ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/$USERNAME"
  chmod 440 "/etc/sudoers.d/$USERNAME"

  echo -e "\nAdding SSH Keys"
  while true; do
    read < /dev/tty -rp 'Enter SSH Key [Empty to skip]: ' sshKey
    if [[ -z "$sshKey" ]]; then
      break
    fi
    SSH_DIR="/home/$USERNAME/.ssh"
    mkdir -p "$SSH_DIR"
    echo "$sshKey" >> "$SSH_DIR/authorized_keys"
    chmod 700 "$SSH_DIR"
    chmod 600 "$SSH_DIR/authorized_keys"
    chown -R "$USERNAME:$USERNAME" "$SSH_DIR"
    echo -e 'Saved SSH Key\n'
  done
fi

# Функция для надежного изменения параметров sshd_config
set_ssh_config() {
  local param="$1"
  local value="$2"
  local config="/etc/ssh/sshd_config"
  if grep -qE "^#?${param}\b" "$config"; then
    sed -i -E "s|^#?${param}\b.*|${param} ${value}|" "$config"
  else
    echo "${param} ${value}" >> "$config"
  fi
}

if [[ "$DISABLE_ROOT" =~ ^([yY][eE][sS]|[yY])$ ]]; then
  echo -e "\nDisabling Root Login..."
  set_ssh_config "PermitRootLogin" "no"
fi

if [[ "$DISABLE_PASSWORD_AUTH" =~ ^([yY][eE][sS]|[yY])$ ]]; then
  echo -e "\nDisabling Password Authentication..."
  set_ssh_config "PasswordAuthentication" "no"
  set_ssh_config "KbdInteractiveAuthentication" "no"
fi

if [[ "$CHANGE_SSH_PORT" =~ ^([yY][eE][sS]|[yY])$ ]]; then
  echo -e "\nChange default SSH port:"
  read < /dev/tty -rp 'Port: ' SSHPORT
  if [[ "$SSHPORT" =~ ^[0-9]+$ ]] && [ "$SSHPORT" -ge 1 ] && [ "$SSHPORT" -le 65535 ]; then
    set_ssh_config "Port" "$SSHPORT"
  else
    echo "Invalid port number, skipping..."
  fi
fi

# Проверка синтаксиса SSH перед перезапуском, чтобы не потерять доступ к серверу
if sshd -t; then
  systemctl restart sshd 2>/dev/null || systemctl restart ssh
else
  echo "Ошибка в конфигурации SSH! Служба не перезапущена."
fi

# Install Docker
if [[ "$INSTALL_DOCKER" =~ ^([yY][eE][sS]|[yY])$ ]]; then
  echo -e
  if [[ -z "$(command -v docker)" ]]; then
    curl -fsSL https://docker.com | bash
  fi
  if [[ -n "$USERNAME" ]]; then
    usermod -aG docker "$USERNAME"
    echo -e "Docker Installed. Added $USERNAME to docker group"
  else
    echo -e "Docker Installed."
  fi
fi

if [[ "$INSTALL_DOCKER_COMPOSE" =~ ^([yY][eE][sS]|[yY])$ ]]; then
  echo -e
  if [[ -z "$(command -v docker-compose)" ]]; then
    curl -L "https://github.com(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
    chmod +x /usr/local/bin/docker-compose
  fi
  echo -e "Docker Compose Installed."
fi

unset LC_ALL
echo -e '\nFinished setup script.'
exit 0
