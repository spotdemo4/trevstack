#!/usr/bin/env bash
# The tests often single-quote text containing $
# shellcheck disable=SC2016

# Tests init.sh. The init flake check runs it from a copy of the template.

set -euo pipefail

# shellcheck source=init.sh
source ./init.sh

template=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp/home XDG_CONFIG_HOME=$tmp/home/.config GIT_CONFIG_NOSYSTEM=1
mkdir "$HOME"

fail() {
  printf 'not ok: %s\n' "$1" >&2
  exit 1
}

assert_eq() {
  local actual=$1 expected=$2 name=$3
  if [[ $actual != "$expected" ]]; then
    fail "$name: expected '$expected', got '$actual'"
  fi
}

# Runs a command that must fail with the expected output.
assert_fails() {
  local expected=$1 output
  shift
  if output=$("$@" 2>&1); then
    fail "$* succeeded"
  fi
  assert_eq "$output" "$expected" "$*"
}

assert_contains() {
  local file=$1 text
  shift
  for text in "$@"; do
    grep -qF -- "$text" "$file" || fail "$file does not contain '$text'"
  done
}

assert_lacks() {
  local file=$1 text
  shift
  for text in "$@"; do
    if grep -qF -- "$text" "$file"; then
      fail "$file contains '$text'"
    fi
  done
}

assert_missing() {
  local path
  for path in "$@"; do
    if [[ -e $path ]]; then
      fail "$path exists"
    fi
  done
}

test_parse_remote() {
  local url expected
  while read -r url expected; do
    parse_remote 'Origin URL' "$url"
    assert_eq "$remote_host $remote_repo_path $remote_web_url" "$expected" "parse_remote $url"
  done <<'EOF'
https://github.com/octo/hello.git github.com octo/hello https://github.com/octo/hello
http://user@git.example.com:3000/octo/hello/ git.example.com:3000 octo/hello https://git.example.com:3000/octo/hello
git@github.com:octo/hello.git github.com octo/hello https://github.com/octo/hello
forgejo@git.example.com:group/sub/hello git.example.com group/sub/hello https://git.example.com/group/sub/hello
ssh://git@git.example.com:2222/group/sub/hello.git git.example.com group/sub/hello https://git.example.com/group/sub/hello
EOF

  assert_fails 'Origin URL cannot contain a query string or fragment.' parse_remote 'Origin URL' 'https://github.com/octo/hello?tab=readme'
  assert_fails 'Repository URL must use HTTPS, SCP, or ssh:// syntax.' parse_remote 'Repository URL' 'ftp://github.com/octo/hello'
  assert_fails 'Repository URL must use HTTPS, SCP, or ssh:// syntax.' parse_remote 'Repository URL' 'octo/hello'
  assert_fails 'Origin URL must identify an owner and repository.' parse_remote 'Origin URL' 'git@github.com:hello.git'
  assert_fails 'Origin URL contains unsupported host or path characters.' parse_remote 'Origin URL' 'https://github.com/octo/hello world'
  assert_fails 'Origin URL contains unsupported host or path characters.' parse_remote 'Origin URL' 'https://github.com/octo/../hello'
}

test_check_tangled_remote() {
  local url
  while read -r url; do
    check_tangled_remote "$url"
  done <<'EOF'
https://tangled.org/octo.example.com/hello
https://tangled.org/@octo.example.com/hello
git@tangled.org:octo.example.com/hello
octo.example.com@knot.example.com:did:plc:abcdefghijklmnopqrstuvwx
ssh://git@knot.example.com:2222/did:plc:abcdefghijklmnopqrstuvwx
EOF

  assert_fails 'Unsupported repository URL.' check_tangled_remote 'ftp://tangled.org/octo/hello'
  assert_fails 'Unsupported repository URL.' check_tangled_remote 'https://tangled.org/octo/hello?tab=readme'
  assert_fails 'Unsupported repository URL.' check_tangled_remote 'https://tangled.org/octo/hello world'
  assert_fails 'Tangled repository URL cannot use github.com.' check_tangled_remote 'git@github.com:octo/hello.git'
}

test_slugify() {
  assert_eq "$(slugify 'Hello World')" hello-world 'slugify Hello World'
  assert_eq "$(slugify ' My_App 2! ')" my-app-2 'slugify My_App 2!'
  assert_fails 'Title must produce a package name beginning with a letter.' slugify '2048'
  assert_fails 'Title must produce a package name beginning with a letter.' slugify '!!!'
}

test_java_package() {
  local base expected
  while read -r base expected; do
    assert_eq "$(java_package "$base")" "$expected" "java_package $base"
  done <<'EOF'
trev.zip/template/stack zip.trev.template.stack
github.com/octo/hello-world com.github.octo.helloworld
git.example.com:3000/Octo/My_App com.example.git.octo.myapp
github.com/2048/class com.github.x2048.xclass
EOF
}

test_nix_string() {
  assert_eq "$(nix_string 'Say "hi" to ${USER} \o/')" 'Say \"hi\" to \${USER} \\o/' nix_string
}

test_json_string() {
  assert_eq "$(json_string 'Say "hi" to ${USER} \o/')" 'Say \"hi\" to ${USER} \\o/' json_string
}

test_replace_literal() (
  cd "$tmp"
  printf 'a.b*c [1] | $x & \\ a.b*c' >file
  ln -s file link
  replace_literal 'a.b*c' 'A|B&\C' file link missing
  assert_eq "$(<file)" 'A|B&\C [1] | $x & \ A|B&\C' replace_literal
  # The symlink must stay a symlink to the same file
  assert_eq "$(readlink link)" file 'replace_literal symlink'
  rm file link
)

test_remove_block() (
  cd "$tmp"
  printf 'a\n\nb\nstart\nc\n\nd\n' >file
  remove_block file start
  assert_eq "$(<file)" $'a\n\nb\nd' 'remove_block to blank line'
  printf 'a\nstart\nb\nend\n\nc\n' >file
  remove_block file start end
  assert_eq "$(<file)" $'a\nc' 'remove_block to end'
  assert_fails 'Unable to find the "start" block in file.' remove_block file start
  rm file
)

test_remove_checks() (
  cd "$tmp"
  cat >flake.nix <<'EOF'
        checks = {
          one = {
            env = {
              A = "a";
            };
          };

          two = {
            script = "";
          };

          three = {
            script = "";
          };
        };
EOF
  remove_checks two missing one
  assert_eq "$(<flake.nix)" $'        checks = {\n          three = {\n            script = "";\n          };\n        };' remove_checks
  rm flake.nix
)

test_remove_empty_let() (
  cd "$tmp"
  printf '      let\n        a = 1;\n      in\n      {\n' >flake.nix
  remove_empty_let
  assert_eq "$(<flake.nix)" $'      let\n        a = 1;\n      in\n      {' 'remove_empty_let with bindings'
  printf '      let\n      in\n      {\n' >flake.nix
  remove_empty_let
  assert_eq "$(<flake.nix)" '      {' 'remove_empty_let without bindings'
  rm flake.nix
)

# Creates the template's upstream repository, which init.sh fetches to find the
# template commit.
create_upstream() {
  git init --quiet "$tmp/upstream"
  cp -a "$template/." "$tmp/upstream"
  git -C "$tmp/upstream" add -A
  git -C "$tmp/upstream" commit --quiet --message 'feat: template'
  git config --global url."$tmp/upstream".insteadOf "$template_url"
  upstream_commit=$(git -C "$tmp/upstream" rev-parse HEAD)
}

# Copies the template into a new repository with an origin remote.
new_project() {
  local dir=$1 origin=$2
  git init --quiet "$dir"
  cp -a "$template/." "$dir"
  git -C "$dir" remote add origin "$origin"
}

# Checks what init.sh does for every project in the current directory.
assert_initialized() {
  local module=$1 slug=$2 description=$3
  assert_missing init.sh init.test.sh template.schema.json
  assert_eq "$(git log --format='%an <%ae> %s')" 'Test User <test@example.com> chore: initialize project' 'commits'
  assert_eq "$(git status --porcelain --untracked-files=all)" '' 'worktree status'
  assert_eq "$(jq -r .commit .template.json)" "$upstream_commit" '.template.json commit'
  # The generated code is replaced by buf generate, which the build sandbox can't run
  assert_eq "$(git grep -n -i -e trevstack -e template/stack -e init.sh -e init.test.sh -- ':!.template.json' ':!.agents/skills/template-sync/SKILL.md' || true)" '' 'template references'
  assert_eq "$(head -n 1 server/go.mod)" "module $module/server" 'server module'
  assert_lacks server/main.go "$module/server/v"
  assert_contains server/default.nix "pname = \"$slug-server\";" 'version = "0.0.1";'
  assert_contains web/default.nix "pname = \"$slug-web\";" 'version = "0.0.1";'
  assert_contains web/package.json "\"name\": \"$slug-web\"," '"version": "0.0.1",' "\"description\": \"$description\","
  assert_contains LICENSE "Copyright (c) $(date +%Y) Test User"
  assert_lacks flake.nix 'nix flake init' 'init = {'
  assert_lacks .gitattributes init
}

test_application() (
  local project=$tmp/hello-world description='Says "hi" to ${USER} \o/'
  new_project "$project" git@github.com:octo/hello-world.git
  cd "$project"
  # "use this template" creates a new commit with the template's tree
  git add -A
  git commit --quiet --message 'Initial commit'
  # The build sandbox has no /usr/bin/env for the shebang
  # GitHub (detected), no Gitea, Forgejo mirror, Tangled mirror, Zed, VS Code,
  # Claude Code, T3 Code, client, Android app
  printf '%s\n' '' n y https://git.example.com/octo/hello-world \
    y octo.example.com@knot.example.com:did:plc:abcdefghijklmnopqrstuvwx '' '' '' '' '' '' |
    bash ./init.sh 'Hello World' "$description"

  assert_initialized github.com/octo/hello-world hello-world 'Says \"hi\" to ${USER} \\o/'
  assert_eq "$(git remote)" $'forgejo\norigin\ntangled' remotes
  assert_eq "$(git remote get-url forgejo)" https://git.example.com/octo/hello-world 'forgejo remote'
  assert_eq "$(git remote get-url tangled)" octo.example.com@knot.example.com:did:plc:abcdefghijklmnopqrstuvwx 'tangled remote'
  assert_contains .tangled/workflows/vulnerable.yaml 'vulnerable-nix:' 'vulnerable-go:' 'vulnerable-rust:' 'vulnerable-npm:' 'vulnerable-android:' 'cargo-audit audit' 'osv-scanner scan source'
  [[ -f .tangled/workflows/check.yaml ]] || fail 'Tangled check workflow is missing'
  assert_eq "$(head -n 1 README.md)" '# <img src="web/public/icons/icon.svg" alt="" height="32"> Hello World' 'README title'
  assert_contains README.md "$description" \
    'https://github.com/octo/hello-world/actions/workflows/check.yaml' \
    'refs/heads/main/client/Cargo.toml'
  assert_contains server/README.md 'ghcr.io/octo/hello-world/server:latest' 'nix run git+https://github.com/octo/hello-world#server'
  assert_contains client/README.md 'docker run ghcr.io/octo/hello-world/client:latest'
  assert_contains flake.nix \
    'description = "Says \"hi\" to \${USER} \\o/";' \
    'client = pkgs.trev.libs.callChecks ./client { inherit self; };' 'integration = {' 'python-lint = {' \
    'actions-gh = {' 'actions-fj = {' 'renovate-gh = {' 'renovate-fj = {'
  assert_lacks flake.nix 'actions-gt = {' 'renovate-gt = {'
  assert_missing .gitea
  assert_contains client/Cargo.toml 'name = "hello-world-client"' 'description = "Says \"hi\" to ${USER} \\o/"'
  assert_contains client/Cargo.lock 'name = "hello-world-client"'
  assert_contains client/src/main.rs 'use hello_world_client::'
  assert_contains .github/renovate.jsonc '"repositories": ["octo/hello-world"]'
  assert_contains .forgejo/renovate.jsonc \
    '"endpoint": "https://git.example.com/api/v1"' \
    '"repositories": ["octo/hello-world"]'
  assert_contains .agents/skills/fix-vulnerable/SKILL.md 'govulncheck, cargo audit, npm audit' '## cargo audit' 'RUSTSEC' 'cargo-audit audit' '`vulnerable-rust`' '## osv-scanner' '`vulnerable-android`'
  [[ -d .zed && -d .vscode && -d .github && -d .forgejo && -d client && -d test && -f t3.json ]] || fail 'application files are missing'
  assert_eq "$(git ls-files .claude)" .claude/skills 'tracked .claude files'
  assert_eq "$(readlink .claude/skills)" ../.agents/skills '.claude/skills target'
  # The Android app moves to the repository's package
  assert_contains android/app/build.gradle.kts \
    'namespace = "com.github.octo.helloworld"' 'applicationId = "com.github.octo.helloworld"'
  assert_contains android/app/src/main/kotlin/com/github/octo/helloworld/MainActivity.kt 'package com.github.octo.helloworld'
  assert_contains android/app/src/test/kotlin/com/github/octo/helloworld/CursorsTest.kt 'import com.github.octo.helloworld.gen.cursor.v1.Cursor'
  assert_missing android/app/src/main/kotlin/zip android/app/src/test/kotlin/zip android/app/src/gen
  assert_contains buf.gen.yaml 'value: com.github.octo.helloworld.gen' 'protoc-gen-trevrpc-kotlin'
  assert_contains android/build.gradle.kts 'version = "0.0.1"'
  assert_contains android/settings.gradle.kts 'rootProject.name = "hello-world"'
  assert_contains android/app/src/main/res/values/strings.xml '<string name="app_name">Hello World</string>'
  assert_contains android/default.nix 'pname = "hello-world-android";' 'version = "0.0.1";' 'description = "Says \"hi\" to \${USER} \\o/";'
  assert_contains flake.nix 'android = ./android;' 'update-android-deps = {' 'trevrpc-kotlin'
  assert_contains AGENTS.md '`server/gen/`, `web/gen/`, `client/src/gen/`, or `android/app/src/gen/`'
  assert_contains README.md '- [android](android/README.md)'
  assert_contains .github/renovate.jsonc 'update-android-deps' '"zip.trev.trevrpc:**",'
)

test_minimal() (
  local project=$tmp/hello-min
  new_project "$project" https://git.example.com/octo/hello-min.git
  cd "$project"
  # nix flake init leaves the template uncommitted and init.sh not executable
  chmod -x init.sh
  # Forgejo (detected), no GitHub, no Gitea, no Tangled, no Zed, no VS Code, no
  # Claude Code, no T3 Code, no client, no Android app
  printf '%s\n' '' n n n n n n n n n | bash init.sh 'Hello Min' 'Says hello'

  assert_initialized git.example.com/octo/hello-min hello-min 'Says hello'
  assert_eq "$(git log --format=%s)" 'chore: initialize project' commits
  assert_eq "$(git remote)" origin remotes
  assert_eq "$(git remote get-url origin)" https://git.example.com/octo/hello-min.git 'origin remote'
  assert_missing .github .gitea .tangled .zed .vscode .claude t3.json client test pyproject.toml android
  [[ -f .agents/skills/template-sync/SKILL.md ]] || fail '.agents/skills is missing'
  assert_contains README.md \
    'https://git.example.com/octo/hello-min/actions?workflow=check.yaml' \
    'logo=forgejo' \
    '- [server](server/README.md)'
  assert_lacks README.md 'client' 'rust' 'android'
  assert_contains server/README.md 'git.example.com/octo/hello-min/server:latest'
  assert_contains .forgejo/renovate.jsonc \
    '"endpoint": "https://git.example.com/api/v1"' \
    '"repositories": ["octo/hello-min"]'
  assert_lacks flake.nix \
    client cargo python playwright ruff trevrpc-rust \
    'integration = {' 'python-lint = {' 'actions-gh = {' 'renovate-gh = {' \
    'actions-gt = {' 'renovate-gt = {'
  assert_contains flake.nix 'actions-fj = {' 'renovate-fj = {'
  assert_contains web/layout/layout.tsx 'on Forgejo'
  assert_lacks .gitattributes Cargo client
  assert_lacks buf.gen.yaml prost trevrpc-rust
  assert_lacks AGENTS.md client android
  assert_contains AGENTS.md '`server/gen/` or `web/gen/`'
  assert_lacks flake.nix android ktlint gradle jdk25 trevrpc-kotlin 'protobuf # protoc' ANDROID osv-scanner
  assert_lacks buf.gen.yaml java kotlin
  assert_lacks treefmt.toml ktlint android
  assert_lacks .gitignore android
  assert_lacks .gitattributes Kotlin android Gradle
  assert_lacks CONTRIBUTING.md android
  assert_lacks .forgejo/renovate.jsonc gradle android zip.trev.trevrpc
  assert_contains .forgejo/renovate.jsonc '"^nix run \\.#update-go-deps$"'
  assert_lacks .forgejo/labeler.yaml kotlin
  assert_lacks .forgejo/workflows/vulnerable.yaml osv-scanner android
  assert_contains .agents/skills/fix-vulnerable/SKILL.md 'runs govulncheck, npm audit, flake-checker' '## govulncheck' '## npm audit' '## flake-checker'
  assert_lacks .agents/skills/fix-vulnerable/SKILL.md cargo RUSTSEC client osv-scanner Android android gradle
)

test_gitea() (
  local project=$tmp/hello-gitea
  new_project "$project" https://gitea.example.com/octo/hello-gitea.git
  cd "$project"
  git add -A
  git commit --quiet --message 'Initial commit'
  # Gitea, GitHub mirror, no Forgejo, Tangled mirror, no Zed, no VS Code, Claude
  # Code, T3 Code, no client, Android app
  printf '%s\n' Gitea y git@github.com:octo/hello-mirror.git n \
    y https://tangled.org/@octo.example.com/hello-gitea n n y y n y |
    bash ./init.sh 'Hello Gitea' 'Says hello'

  assert_initialized gitea.example.com/octo/hello-gitea hello-gitea 'Says hello'
  assert_eq "$(git remote)" $'github\norigin\ntangled' remotes
  assert_eq "$(git remote get-url github)" git@github.com:octo/hello-mirror.git 'github remote'
  assert_eq "$(git remote get-url tangled)" https://tangled.org/@octo.example.com/hello-gitea 'tangled remote'
  assert_missing .forgejo .zed .vscode client test
  [[ -L .claude/skills && -f .claude/skills/template-sync/SKILL.md ]] || fail '.claude/skills is missing'
  [[ -f t3.json ]] || fail 't3.json is missing'
  assert_contains README.md \
    'https://gitea.example.com/octo/hello-gitea/actions?workflow=check.yaml' \
    'logo=gitea'
  assert_contains server/README.md 'gitea.example.com/octo/hello-gitea/server:latest'
  assert_contains web/layout/layout.tsx 'on Gitea'
  assert_contains flake.nix 'actions-gt = {' 'renovate-gt = {' 'actions-gh = {' 'renovate-gh = {'
  assert_lacks flake.nix 'actions-fj = {' 'renovate-fj = {'
  assert_contains .gitea/renovate.jsonc \
    '"platform": "gitea"' \
    '"endpoint": "https://gitea.example.com/api/v1"' \
    '"repositories": ["octo/hello-gitea"]'
  assert_contains .github/renovate.jsonc '"repositories": ["octo/hello-mirror"]'
  # The client is removed from every kept forge's configuration
  assert_lacks .gitea/workflows/release.yaml client
  assert_lacks .gitea/workflows/vulnerable.yaml cargo
  assert_contains .tangled/workflows/check.yaml 'nix flake check'
  assert_contains .tangled/workflows/vulnerable.yaml 'vulnerable-nix:' 'vulnerable-go:' 'vulnerable-npm:'
  assert_lacks .tangled/workflows/vulnerable.yaml cargo rust client
  assert_lacks .gitea/renovate.jsonc cargo
  assert_lacks .github/workflows/release.yaml client
  assert_lacks .agents/skills/fix-vulnerable/SKILL.md cargo RUSTSEC client
  assert_contains .agents/skills/fix-vulnerable/SKILL.md '(`vulnerable-nix`, `vulnerable-go`, `vulnerable-npm`, `vulnerable-android`)' '## osv-scanner'
  # The Android app is kept without the client
  assert_contains AGENTS.md '`server/gen/`, `web/gen/`, or `android/app/src/gen/`'
  assert_contains android/app/build.gradle.kts 'applicationId = "com.example.gitea.octo.hellogitea"'
  assert_contains flake.nix 'android = ./android;' 'trevrpc-kotlin' './android/app/src/gen'
  assert_lacks flake.nix trevrpc-rust
  assert_contains .gitea/renovate.jsonc 'update-android-deps'
  assert_lacks .gitea/renovate.jsonc cargo
)

# Runs the t3.json worktree setup script with a direnv stub that logs its calls.
test_t3_worktree_setup() (
  local cmd root=$tmp/t3/root worktree=$tmp/t3/worktree
  cmd=$(jq -r '.scripts[] | select(.runOnWorktreeCreate) | .command' "$template/t3.json")
  assert_eq "$(jq '.scripts[] | select(.runOnWorktreeCreate) | .async' "$template/t3.json")" false \
    'agents wait for the worktree setup script'
  mkdir -p "$tmp/t3/bin"
  printf '#!%s\nprintf "%%s\\n" "$*" >>"$PWD/direnv.log"\n' "$BASH" >"$tmp/t3/bin/direnv"
  chmod +x "$tmp/t3/bin/direnv"

  setup_worktree() {
    rm -rf "$root" "$worktree"
    mkdir -p "$root" "$worktree"
  }
  run_setup() {
    (cd "$worktree" && T3CODE_PROJECT_ROOT=$root PATH=$tmp/t3/bin:$PATH sh -c "$cmd") || fail 't3.json worktree setup failed'
    assert_eq "$(cat "$worktree/direnv.log")" $'allow\nexec . true' 'direnv calls'
  }

  # The project root has no .env or .envrc.local, as after init.sh
  setup_worktree
  run_setup
  assert_missing "$worktree/.env" "$worktree/.envrc.local"

  # The project root's .env and .envrc.local are copied
  setup_worktree
  printf 'KEY=value\n' >"$root/.env"
  printf 'export KEY=value\n' >"$root/.envrc.local"
  run_setup
  assert_eq "$(cat "$worktree/.env")" KEY=value '.env copied from the root'
  assert_eq "$(cat "$worktree/.envrc.local")" 'export KEY=value' '.envrc.local copied from the root'

  # Existing files in the worktree are kept
  setup_worktree
  printf 'KEY=value\n' >"$root/.env"
  printf 'export KEY=value\n' >"$root/.envrc.local"
  printf 'KEY=other\n' >"$worktree/.env"
  printf 'export KEY=other\n' >"$worktree/.envrc.local"
  run_setup
  assert_eq "$(cat "$worktree/.env")" KEY=other 'existing .env'
  assert_eq "$(cat "$worktree/.envrc.local")" 'export KEY=other' 'existing .envrc.local'
)

test_rollback() (
  local project=$tmp/rollback head mode
  new_project "$project" git@github.com:octo/rollback.git
  cd "$project"
  git add -A
  git commit --quiet --message 'Initial commit'
  head=$(git rev-parse HEAD)
  mode=$(stat -c %a init.sh)

  touch untracked
  assert_fails 'Commit or discard all existing worktree changes before running the initializer.' \
    bash ./init.sh Rollback Rollback </dev/null
  rm untracked

  # The forge and mirror URLs are read before the template is changed
  assert_fails 'Forge must be github, gitea or forgejo.' \
    bash ./init.sh Rollback Rollback < <(printf '%s\n' gitlab)
  assert_fails 'Gitea origin URL cannot use github.com.' \
    bash ./init.sh Rollback Rollback < <(printf '%s\n' gitea)
  assert_fails 'Repository URL must use HTTPS, SCP, or ssh:// syntax.' \
    bash ./init.sh Rollback Rollback < <(printf '%s\n' '' n y ftp://git.example.com/octo/rollback)
  assert_fails 'Gitea repository URL cannot use github.com.' \
    bash ./init.sh Rollback Rollback < <(printf '%s\n' github y https://github.com/octo/rollback)
  assert_fails 'Unsupported repository URL.' \
    bash ./init.sh Rollback Rollback < <(printf '%s\n' '' n n y 'https://tangled.org/octo/roll back')
  assert_fails 'Tangled repository URL cannot use github.com.' \
    bash ./init.sh Rollback Rollback < <(printf '%s\n' '' n n y https://github.com/octo/rollback)

  # Generating code fails after the new repository has replaced the old one, and
  # the answers include declining Claude Code and T3 Code, which deletes .claude
  # and t3.json
  mkdir "$tmp/failing"
  printf '#!%s\nexit 1\n' "$BASH" >"$tmp/failing/nix"
  chmod +x "$tmp/failing/nix"
  assert_fails '' env PATH="$tmp/failing:$PATH" \
    bash ./init.sh Rollback Rollback < <(printf '%s\n' '' n y https://git.example.com/octo/rollback n '' '' n n '')

  assert_eq "$(git rev-parse HEAD)" "$head" HEAD
  assert_eq "$(git status --porcelain --untracked-files=all)" '' 'worktree status'
  assert_eq "$(git remote)" origin remotes
  assert_eq "$(stat -c %a init.sh)" "$mode" 'init.sh mode'
  assert_missing "$tmp"/.rollback.git-* .template.json
)

git config --global user.name 'Test User'
git config --global user.email test@example.com
git config --global init.defaultBranch main

# The build sandbox has no network or flake inputs, so stand in for the nix
# commands that init.sh runs. nix fmt runs its formatter. nix run .#configure
# runs buf generate, npm install and go mod tidy, which download dependencies,
# so it only updates the module path in the generated Go code.
template_base=${template_url#https://}
mkdir "$tmp/bin"
cat >"$tmp/bin/nix" <<EOF
#!$BASH
case \$* in
  fmt)
    TREEFMT_TREE_ROOT=\$PWD exec treefmt
    ;;
  'run .#configure')
    base=\$(sed -n 's|^module \(.*\)/server\$|\1|p' server/go.mod)
    grep -rlF "$template_base" server/gen | xargs sed -i "s|$template_base|\$base|g"
    ;;
  *)
    exit 1
    ;;
esac
EOF
chmod +x "$tmp/bin/nix"
PATH=$tmp/bin:$PATH

create_upstream
for test in test_parse_remote test_check_tangled_remote test_slugify test_java_package test_nix_string test_json_string test_replace_literal test_remove_block test_remove_checks test_remove_empty_let test_application test_minimal test_gitea test_t3_worktree_setup test_rollback; do
  "$test"
  printf 'ok: %s\n' "$test"
done
