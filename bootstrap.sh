#!/usr/bin/env bash
set -euo pipefail

PROGRAM_NAME="mac-nix-bootstrapper"

MODE="interactive"
YES=0
DRY_RUN=0
SKIP_SSH_SETUP=0

CONFIG_REPO=""
CONFIG_DIR=""
FLAKE_KEY=""
HOST_NAME=""
HOST_DIR=""
USERNAME=""
USER_HOME=""
SYSTEM_ARCH=""
GIT_USER_NAME=""
GIT_USER_EMAIL=""
ANSWERS_FILE=""
LOG_DIR=""

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
USER_LOG_FILE=""
REPO_LOG_FILE=""

usage() {
  cat <<'USAGE'
Usage: bootstrap.sh [options]

Options:
  --mode interactive|non-interactive
  --config-repo <git-url>
  --config-dir <path>
  --flake-key <slug>
  --host-name <display-name>
  --host-dir <directory-slug>
  --username <name>
  --user-home <absolute-path>
  --system-arch aarch64-darwin|x86_64-darwin
  --git-user-name <name>
  --git-user-email <email>
  --answers-file <path>
  --log-dir <path>
  --skip-ssh-setup
  --yes
  --dry-run
  -h, --help

Environment fallbacks:
  BOOTSTRAP_CONFIG_REPO
  BOOTSTRAP_CONFIG_DIR
  BOOTSTRAP_FLAKE_KEY
  BOOTSTRAP_HOST_NAME
  BOOTSTRAP_HOST_DIR
  BOOTSTRAP_USERNAME
  BOOTSTRAP_USER_HOME
  BOOTSTRAP_SYSTEM_ARCH
  BOOTSTRAP_GIT_USER_NAME
  BOOTSTRAP_GIT_USER_EMAIL
USAGE
}

log_line() {
  local level="$1"
  shift
  local msg="$*"
  local line="[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $msg"
  printf '%s\n' "$line"
  if [[ -n "$USER_LOG_FILE" ]]; then
    printf '%s\n' "$line" >> "$USER_LOG_FILE"
  fi
  if [[ -n "$REPO_LOG_FILE" ]]; then
    printf '%s\n' "$line" >> "$REPO_LOG_FILE"
  fi
}

info() {
  log_line "INFO" "$*"
}

warn() {
  log_line "WARN" "$*"
}

die() {
  log_line "ERROR" "$*"
  exit 1
}

run_cmd() {
  info "+ $*"
  if (( DRY_RUN )); then
    return 0
  fi

  local tmp_file
  tmp_file="$(mktemp)"
  if "$@" >"$tmp_file" 2>&1; then
    while IFS= read -r line; do
      log_line "CMD" "$line"
    done <"$tmp_file"
    rm -f "$tmp_file"
    return 0
  fi

  local status=$?
  while IFS= read -r line; do
    log_line "CMD" "$line"
  done <"$tmp_file"
  rm -f "$tmp_file"
  return "$status"
}

run_interactive_cmd() {
  info "+ $*"
  if (( DRY_RUN )); then
    return 0
  fi
  "$@"
}

confirm() {
  local prompt="$1"
  if (( YES )); then
    return 0
  fi

  local answer
  read -r -p "$prompt [y/N]: " answer
  case "$answer" in
    y|Y|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

slugify_key() {
  local raw="$1"
  local slug
  slug="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/_/g; s/_+/_/g; s/^_+//; s/_+$//')"
  if [[ -z "$slug" ]]; then
    slug="primary"
  fi
  if [[ "$slug" =~ ^[0-9] ]]; then
    slug="host_${slug}"
  fi
  printf '%s\n' "$slug"
}

detect_hostname() {
  local key
  local value
  for key in LocalHostName HostName ComputerName; do
    value="$(scutil --get "$key" 2>/dev/null || true)"
    if [[ -n "$value" ]]; then
      printf '%s\n' "$value"
      return 0
    fi
  done
  printf '%s\n' "mac-host"
}

detect_arch() {
  case "$(uname -m)" in
    arm64) printf '%s\n' "aarch64-darwin" ;;
    x86_64) printf '%s\n' "x86_64-darwin" ;;
    *) printf '%s\n' "aarch64-darwin" ;;
  esac
}

detect_brew_prefix() {
  if command -v brew >/dev/null 2>&1; then
    brew --prefix
    return 0
  fi
  if [[ "$SYSTEM_ARCH" == "aarch64-darwin" ]]; then
    printf '%s\n' "/opt/homebrew"
  else
    printf '%s\n' "/usr/local"
  fi
}

json_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

prompt_value() {
  local var_name="$1"
  local label="$2"
  local required="$3"
  local current="${!var_name}"
  local input

  read -r -p "$label [$current]: " input
  if [[ -n "$input" ]]; then
    printf -v "$var_name" '%s' "$input"
  fi

  if [[ "$required" == "required" && -z "${!var_name}" ]]; then
    die "$label is required"
  fi
}

init_user_log() {
  local resolved_log_dir="${LOG_DIR:-$HOME/Library/Logs/mac-nix-bootstrapper}"
  mkdir -p "$resolved_log_dir"
  USER_LOG_FILE="$resolved_log_dir/${TIMESTAMP}.log"
  touch "$USER_LOG_FILE"
  info "User log file: $USER_LOG_FILE"
}

init_repo_artifacts() {
  mkdir -p "$CONFIG_DIR/.bootstrapper/logs"
  REPO_LOG_FILE="$CONFIG_DIR/.bootstrapper/logs/${TIMESTAMP}.log"
  touch "$REPO_LOG_FILE"

  if [[ -z "$ANSWERS_FILE" ]]; then
    ANSWERS_FILE="$CONFIG_DIR/.bootstrapper/last-run.json"
  fi

  info "Repo log file: $REPO_LOG_FILE"
  info "Answers file: $ANSWERS_FILE"
}

write_answers_file() {
  mkdir -p "$(dirname "$ANSWERS_FILE")"
  cat > "$ANSWERS_FILE" <<JSON
{
  "mode": "$(json_escape "$MODE")",
  "configRepo": "$(json_escape "$CONFIG_REPO")",
  "configDir": "$(json_escape "$CONFIG_DIR")",
  "flakeKey": "$(json_escape "$FLAKE_KEY")",
  "hostName": "$(json_escape "$HOST_NAME")",
  "hostDir": "$(json_escape "$HOST_DIR")",
  "username": "$(json_escape "$USERNAME")",
  "userHome": "$(json_escape "$USER_HOME")",
  "systemArch": "$(json_escape "$SYSTEM_ARCH")",
  "gitUserName": "$(json_escape "$GIT_USER_NAME")",
  "gitUserEmail": "$(json_escape "$GIT_USER_EMAIL")",
  "skipSshSetup": $SKIP_SSH_SETUP,
  "dryRun": $DRY_RUN,
  "timestamp": "$(json_escape "$TIMESTAMP")"
}
JSON
  info "Wrote answers snapshot: $ANSWERS_FILE"
}

ensure_modern_mac() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    die "This bootstrapper supports modern macOS only."
  fi
}

ensure_xcode_clt() {
  if xcode-select -p >/dev/null 2>&1; then
    info "Xcode Command Line Tools already installed."
    return 0
  fi

  warn "Xcode Command Line Tools are not installed."
  run_interactive_cmd xcode-select --install || true
  die "Install Xcode Command Line Tools, then re-run bootstrap.sh."
}

ensure_nix_installed() {
  if command -v nix >/dev/null 2>&1; then
    info "Nix already installed."
    return 0
  fi

  info "Installing upstream Nix (multi-user daemon mode)."
  run_cmd bash -lc 'curl -L https://nixos.org/nix/install | sh -s -- --daemon'
}

ensure_nix_features() {
  local conf_dir="$HOME/.config/nix"
  local conf_file="$conf_dir/nix.conf"
  mkdir -p "$conf_dir"

  if [[ ! -f "$conf_file" ]]; then
    cat > "$conf_file" <<'CONF'
experimental-features = nix-command flakes
CONF
    info "Created $conf_file with nix-command and flakes enabled."
    return 0
  fi

  if grep -Eq '^experimental-features[[:space:]]*=.*nix-command.*flakes' "$conf_file"; then
    info "nix-command/flakes already enabled in $conf_file"
    return 0
  fi

  printf '\nexperimental-features = nix-command flakes\n' >> "$conf_file"
  info "Appended nix-command/flakes to $conf_file"
}

nix_sanity_checks() {
  run_cmd nix --extra-experimental-features 'nix-command flakes' config check || warn "nix config check reported issues."
  if command -v nix-shell >/dev/null 2>&1; then
    run_cmd nix-shell -p nix-info --run 'nix-info -m' || warn "nix-info diagnostic failed."
  fi
}

ensure_homebrew_installed() {
  local brew_prefix
  brew_prefix="$(detect_brew_prefix)"

  if [[ -x "$brew_prefix/bin/brew" ]]; then
    info "Homebrew already installed at $brew_prefix"
  else
    info "Installing Homebrew."
    run_cmd /bin/bash -lc 'curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh | bash'
  fi

  if [[ -x "$brew_prefix/bin/brew" ]]; then
    eval "$($brew_prefix/bin/brew shellenv zsh)"
    info "Initialized Homebrew shellenv for current run from $brew_prefix"
  else
    warn "Homebrew binary still not found at expected prefix: $brew_prefix"
  fi
}

default_config_dir_from_repo() {
  local repo_url="$1"
  local repo_name
  repo_name="$(basename "$repo_url")"
  repo_name="${repo_name%.git}"
  printf '%s\n' "$HOME/src/$repo_name"
}

resolve_defaults() {
  CONFIG_REPO="${CONFIG_REPO:-${BOOTSTRAP_CONFIG_REPO:-}}"
  CONFIG_DIR="${CONFIG_DIR:-${BOOTSTRAP_CONFIG_DIR:-}}"
  FLAKE_KEY="${FLAKE_KEY:-${BOOTSTRAP_FLAKE_KEY:-}}"
  HOST_NAME="${HOST_NAME:-${BOOTSTRAP_HOST_NAME:-}}"
  HOST_DIR="${HOST_DIR:-${BOOTSTRAP_HOST_DIR:-}}"
  USERNAME="${USERNAME:-${BOOTSTRAP_USERNAME:-}}"
  USER_HOME="${USER_HOME:-${BOOTSTRAP_USER_HOME:-}}"
  SYSTEM_ARCH="${SYSTEM_ARCH:-${BOOTSTRAP_SYSTEM_ARCH:-}}"
  GIT_USER_NAME="${GIT_USER_NAME:-${BOOTSTRAP_GIT_USER_NAME:-}}"
  GIT_USER_EMAIL="${GIT_USER_EMAIL:-${BOOTSTRAP_GIT_USER_EMAIL:-}}"

  if [[ -z "$USERNAME" ]]; then
    USERNAME="$(id -un)"
  fi

  if [[ -z "$USER_HOME" ]]; then
    USER_HOME="$(dscl . -read "/Users/$USERNAME" NFSHomeDirectory 2>/dev/null | awk '{print $2}' || true)"
  fi
  if [[ -z "$USER_HOME" ]]; then
    USER_HOME="$HOME"
  fi

  if [[ -z "$HOST_NAME" ]]; then
    HOST_NAME="$(detect_hostname)"
  fi

  if [[ -z "$SYSTEM_ARCH" ]]; then
    SYSTEM_ARCH="$(detect_arch)"
  fi

  if [[ -z "$FLAKE_KEY" ]]; then
    FLAKE_KEY="$(slugify_key "$HOST_NAME")"
  fi

  if [[ -z "$HOST_DIR" ]]; then
    HOST_DIR="$FLAKE_KEY"
  fi

  if [[ -z "$CONFIG_DIR" ]]; then
    if [[ -n "$CONFIG_REPO" ]]; then
      CONFIG_DIR="$(default_config_dir_from_repo "$CONFIG_REPO")"
    else
      CONFIG_DIR="$HOME/src/nix-config"
    fi
  fi

  if [[ -z "$GIT_USER_NAME" ]]; then
    GIT_USER_NAME="$(git config --global user.name 2>/dev/null || true)"
  fi
  if [[ -z "$GIT_USER_NAME" ]]; then
    GIT_USER_NAME="Your Name"
  fi

  if [[ -z "$GIT_USER_EMAIL" ]]; then
    GIT_USER_EMAIL="$(git config --global user.email 2>/dev/null || true)"
  fi
  if [[ -z "$GIT_USER_EMAIL" ]]; then
    GIT_USER_EMAIL="you@example.com"
  fi
}

interactive_prompts() {
  info "Interactive mode: confirm or edit detected values."

  prompt_value CONFIG_REPO "Config repo URL" optional
  prompt_value CONFIG_DIR "Config repo directory" required
  prompt_value HOST_NAME "Host display name" required

  FLAKE_KEY="$(slugify_key "$FLAKE_KEY")"
  prompt_value FLAKE_KEY "Flake key (slug)" required
  FLAKE_KEY="$(slugify_key "$FLAKE_KEY")"

  prompt_value HOST_DIR "Host directory slug" required
  prompt_value USERNAME "Username" required
  prompt_value USER_HOME "User home path" required
  prompt_value SYSTEM_ARCH "System arch (aarch64-darwin or x86_64-darwin)" required
  prompt_value GIT_USER_NAME "Git user name" required
  prompt_value GIT_USER_EMAIL "Git user email" required

  info "Planned values:"
  info "  configRepo: ${CONFIG_REPO:-<existing local repo>}"
  info "  configDir: $CONFIG_DIR"
  info "  flakeKey: $FLAKE_KEY"
  info "  hostName: $HOST_NAME"
  info "  hostDir: $HOST_DIR"
  info "  username: $USERNAME"
  info "  userHome: $USER_HOME"
  info "  systemArch: $SYSTEM_ARCH"

  confirm "Proceed with these values?" || die "Cancelled by user"
}

validate_non_interactive_requirements() {
  if [[ -z "$CONFIG_REPO" && ! -d "$CONFIG_DIR/.git" ]]; then
    die "Non-interactive mode requires --config-repo (or BOOTSTRAP_CONFIG_REPO) when --config-dir is not an existing git repo."
  fi
}

clone_or_use_repo() {
  if [[ -d "$CONFIG_DIR/.git" ]]; then
    info "Using existing config repo at $CONFIG_DIR"
    if [[ -z "$CONFIG_REPO" ]]; then
      CONFIG_REPO="$(git -C "$CONFIG_DIR" remote get-url origin 2>/dev/null || true)"
    fi
    return 0
  fi

  [[ -n "$CONFIG_REPO" ]] || die "Config repo URL is required to clone into $CONFIG_DIR"
  mkdir -p "$(dirname "$CONFIG_DIR")"
  run_cmd git clone "$CONFIG_REPO" "$CONFIG_DIR"
}

create_scaffold_files() {
  local user_dir="$CONFIG_DIR/users/$USERNAME"
  local host_dir_path="$CONFIG_DIR/hosts/$HOST_DIR"

  mkdir -p "$CONFIG_DIR/modules" "$host_dir_path" "$user_dir"

  cat > "$CONFIG_DIR/flake.nix" <<EOF_FLAKE
{
  description = "macOS configuration (nix-darwin + home-manager)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    darwin.url = "github:nix-darwin/nix-darwin";
    darwin.inputs.nixpkgs.follows = "nixpkgs";

    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = inputs@{ darwin, home-manager, ... }:
  let
    mkDarwin = { hostDir, hostName, username, system }:
      darwin.lib.darwinSystem {
        inherit system;
        modules = [
          ./hosts/\${hostDir}/darwin.nix
          ({ ... }: { networking.hostName = hostName; })

          home-manager.darwinModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.users.\${username} = import ./users/\${username}/home.nix;
          }
        ];
      };
  in
  {
    darwinConfigurations = {
      "$FLAKE_KEY" = mkDarwin {
        hostDir = "$HOST_DIR";
        hostName = "$HOST_NAME";
        username = "$USERNAME";
        system = "$SYSTEM_ARCH";
      };
    };
  };
}
EOF_FLAKE

  cat > "$CONFIG_DIR/modules/common.nix" <<EOF_COMMON
{ pkgs, ... }:

{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  users.users.$USERNAME = {
    name = "$USERNAME";
    home = "$USER_HOME";
    shell = pkgs.zsh;
  };

  system.primaryUser = "$USERNAME";
  system.stateVersion = 5;
}
EOF_COMMON

  cat > "$CONFIG_DIR/modules/defaults.nix" <<'EOF_DEFAULTS'
{ ... }:

{
  system.defaults = {
    finder.AppleShowAllExtensions = true;
  };
}
EOF_DEFAULTS

  cat > "$CONFIG_DIR/modules/shells.nix" <<'EOF_SHELLS'
{ ... }:

{
  programs.zsh.enable = true;
}
EOF_SHELLS

  cat > "$CONFIG_DIR/modules/devtools.nix" <<'EOF_DEVTOOLS'
{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    git
    vim
  ];

  homebrew = {
    enable = true;
    enableZshIntegration = true;
    casks = [ ];
  };
}
EOF_DEVTOOLS

  cat > "$host_dir_path/darwin.nix" <<'EOF_DARWIN'
{ ... }:

{
  imports = [
    ../../modules/common.nix
    ../../modules/defaults.nix
    ../../modules/shells.nix
    ../../modules/devtools.nix
  ];
}
EOF_DARWIN

  cat > "$user_dir/home.nix" <<EOF_HOME
{ pkgs, ... }:

{
  home.stateVersion = "24.11";

  home.packages = with pkgs; [
    ripgrep
    fd
    jq
  ];

  programs.git = {
    enable = true;
    settings = {
      user = {
        name = "$GIT_USER_NAME";
        email = "$GIT_USER_EMAIL";
      };
      pull.rebase = true;
      fetch.prune = true;
    };
  };

  programs.zsh = {
    enable = true;
    enableCompletion = true;
  };
}
EOF_HOME

  info "Created baseline nix-darwin/home-manager scaffold in $CONFIG_DIR"
}

ensure_or_init_config_files() {
  if [[ -f "$CONFIG_DIR/flake.nix" ]]; then
    info "Existing flake detected; bootstrapper will not overwrite repo configuration files."
    return 0
  fi

  info "No flake.nix found. Planned scaffold files will be created:"
  info "  - flake.nix"
  info "  - modules/common.nix"
  info "  - modules/defaults.nix"
  info "  - modules/shells.nix"
  info "  - modules/devtools.nix"
  info "  - hosts/$HOST_DIR/darwin.nix"
  info "  - users/$USERNAME/home.nix"

  if ! confirm "Write these files?"; then
    die "Cancelled before writing configuration files."
  fi

  (( DRY_RUN )) && return 0
  create_scaffold_files
}

ensure_user_owned_lockfile() {
  if [[ ! -f "$CONFIG_DIR/flake.lock" ]]; then
    info "Generating flake.lock as user before privileged activation."
    run_cmd bash -lc "cd '$CONFIG_DIR' && nix --extra-experimental-features 'nix-command flakes' flake lock"
    return 0
  fi

  local owner
  owner="$(stat -f '%Su' "$CONFIG_DIR/flake.lock")"
  if [[ "$owner" == "$USERNAME" ]]; then
    info "flake.lock ownership is already correct ($owner)."
    return 0
  fi

  warn "flake.lock owner is '$owner'; expected '$USERNAME'."
  if confirm "Fix ownership now with sudo chown?"; then
    run_cmd sudo chown "$USERNAME":staff "$CONFIG_DIR/flake.lock"
  fi
}

check_flake_key_exists() {
  if ! run_cmd bash -lc "cd '$CONFIG_DIR' && nix --extra-experimental-features 'nix-command flakes' eval .#darwinConfigurations.$FLAKE_KEY.system"; then
    warn "Flake key '$FLAKE_KEY' was not found in darwinConfigurations."
    run_cmd bash -lc "cd '$CONFIG_DIR' && nix --extra-experimental-features 'nix-command flakes' eval --json .#darwinConfigurations --apply builtins.attrNames" || true
    die "Use --flake-key with a valid darwinConfigurations key."
  fi
}

validate_required_options() {
  run_cmd bash -lc "cd '$CONFIG_DIR' && nix --extra-experimental-features 'nix-command flakes' eval --raw .#darwinConfigurations.$FLAKE_KEY.config.system.primaryUser" || \
    warn "Could not verify system.primaryUser via nix eval. Ensure it is set for root activation."

  run_cmd bash -lc "cd '$CONFIG_DIR' && nix --extra-experimental-features 'nix-command flakes' eval --raw .#darwinConfigurations.$FLAKE_KEY.config.users.users.$USERNAME.home" || \
    warn "Could not verify users.users.$USERNAME.home via nix eval. Ensure user definition exists."
}

handle_etc_conflicts_if_present() {
  local output_file="$1"
  if ! grep -q 'Unexpected files in /etc, aborting activation' "$output_file"; then
    return 1
  fi

  warn "Detected /etc conflict with nix-darwin activation."
  if ! confirm "Rename /etc/bashrc and /etc/zshrc to *.before-nix-darwin if present?"; then
    die "Activation blocked by /etc conflicts; user declined automated remediation."
  fi

  if [[ -f /etc/bashrc ]]; then
    run_cmd sudo mv /etc/bashrc /etc/bashrc.before-nix-darwin
  fi
  if [[ -f /etc/zshrc ]]; then
    run_cmd sudo mv /etc/zshrc /etc/zshrc.before-nix-darwin
  fi

  return 0
}

run_initial_switch() {
  local output_file
  output_file="$(mktemp)"
  local status=0

  local -a switch_cmd
  if command -v darwin-rebuild >/dev/null 2>&1; then
    switch_cmd=(sudo darwin-rebuild switch --flake ".#$FLAKE_KEY")
  else
    switch_cmd=(sudo env HOME=/var/root /nix/var/nix/profiles/default/bin/nix --extra-experimental-features "nix-command flakes" run github:nix-darwin/nix-darwin -- switch --flake ".#$FLAKE_KEY")
  fi

  info "Running first activation command from config repo."
  info "+ (cd $CONFIG_DIR && ${switch_cmd[*]})"
  if (( DRY_RUN )); then
    rm -f "$output_file"
    return 0
  fi

  if (cd "$CONFIG_DIR" && "${switch_cmd[@]}") >"$output_file" 2>&1; then
    while IFS= read -r line; do
      log_line "CMD" "$line"
    done <"$output_file"
    rm -f "$output_file"
    return 0
  fi

  status=$?
  while IFS= read -r line; do
    log_line "CMD" "$line"
  done <"$output_file"

  if handle_etc_conflicts_if_present "$output_file"; then
    rm -f "$output_file"
    info "Retrying activation after /etc remediation."
    run_initial_switch
    return $?
  fi

  rm -f "$output_file"
  return "$status"
}

optional_ssh_setup() {
  if (( SKIP_SSH_SETUP )); then
    info "Skipping SSH setup by request."
    return 0
  fi

  if [[ "$MODE" == "non-interactive" ]]; then
    info "Skipping SSH setup in non-interactive mode (use dedicated workflow if needed)."
    return 0
  fi

  if ! confirm "Run optional GitHub SSH key setup now?"; then
    return 0
  fi

  local key_path="$HOME/.ssh/id_ed25519"
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"

  if [[ ! -f "$key_path" ]]; then
    run_interactive_cmd ssh-keygen -t ed25519 -C "$PROGRAM_NAME-$(detect_hostname)" -f "$key_path"
  else
    info "SSH key already exists at $key_path"
  fi

  local ssh_config="$HOME/.ssh/config"
  local marker_begin="# BEGIN mac-nix-bootstrapper github"
  local marker_end="# END mac-nix-bootstrapper github"

  touch "$ssh_config"
  chmod 600 "$ssh_config"

  if ! grep -qF "$marker_begin" "$ssh_config"; then
    cat >> "$ssh_config" <<EOF_SSH
$marker_begin
Host github.com
  HostName github.com
  User git
  AddKeysToAgent yes
  UseKeychain yes
  IdentityFile ~/.ssh/id_ed25519
$marker_end
EOF_SSH
    info "Appended GitHub SSH host block to $ssh_config"
  fi

  run_interactive_cmd ssh-add --apple-use-keychain "$key_path"

  if command -v pbcopy >/dev/null 2>&1; then
    pbcopy < "$key_path.pub"
    info "Copied public key to clipboard."
  fi

  info "Add the key in GitHub: Settings -> SSH and GPG keys -> New SSH key"
  info "Test with: ssh -T git@github.com"
}

post_activation_notes() {
  if [[ -x /run/current-system/sw/bin/darwin-rebuild ]]; then
    info "darwin-rebuild available at /run/current-system/sw/bin/darwin-rebuild"
  else
    warn "darwin-rebuild was not found at /run/current-system/sw/bin/darwin-rebuild"
  fi

  info "Ongoing workflow:"
  info "  sudo darwin-rebuild switch --flake \".#$FLAKE_KEY\""
  info "  nix flake update"
  info "  nix flake check"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode)
        MODE="$2"
        shift 2
        ;;
      --config-repo)
        CONFIG_REPO="$2"
        shift 2
        ;;
      --config-dir)
        CONFIG_DIR="$2"
        shift 2
        ;;
      --flake-key)
        FLAKE_KEY="$2"
        shift 2
        ;;
      --host-name)
        HOST_NAME="$2"
        shift 2
        ;;
      --host-dir)
        HOST_DIR="$2"
        shift 2
        ;;
      --username)
        USERNAME="$2"
        shift 2
        ;;
      --user-home)
        USER_HOME="$2"
        shift 2
        ;;
      --system-arch)
        SYSTEM_ARCH="$2"
        shift 2
        ;;
      --git-user-name)
        GIT_USER_NAME="$2"
        shift 2
        ;;
      --git-user-email)
        GIT_USER_EMAIL="$2"
        shift 2
        ;;
      --answers-file)
        ANSWERS_FILE="$2"
        shift 2
        ;;
      --log-dir)
        LOG_DIR="$2"
        shift 2
        ;;
      --skip-ssh-setup)
        SKIP_SSH_SETUP=1
        shift
        ;;
      --yes)
        YES=1
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done

  case "$MODE" in
    interactive|non-interactive) ;;
    *) die "Invalid --mode: $MODE" ;;
  esac
}

main() {
  parse_args "$@"
  ensure_modern_mac
  init_user_log

  resolve_defaults

  if [[ "$MODE" == "interactive" ]]; then
    interactive_prompts
  else
    validate_non_interactive_requirements
  fi

  clone_or_use_repo
  init_repo_artifacts
  write_answers_file

  ensure_xcode_clt
  ensure_nix_installed
  ensure_nix_features
  nix_sanity_checks
  ensure_homebrew_installed

  ensure_or_init_config_files
  ensure_user_owned_lockfile
  check_flake_key_exists
  validate_required_options

  if ! confirm "Apply bootstrap plan and run activation now?"; then
    die "Cancelled before activation."
  fi

  if ! run_initial_switch; then
    die "Activation failed. See logs above and the persisted log files for details."
  fi

  optional_ssh_setup
  post_activation_notes

  info "Bootstrap completed."
  info "Artifact files:"
  info "  $ANSWERS_FILE"
  info "  $REPO_LOG_FILE"
  info "  $USER_LOG_FILE"
}

main "$@"
