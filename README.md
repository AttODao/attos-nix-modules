# attos-nix-modules

AttODaoの共通NixOS設定。全ホストでHome Managerを組み込み、機能ごとのenableでシステム設定と全HMユーザーの設定をまとめて有効化する。

各moduleのpackage/version、設定項目、設定例、注意点は[Wiki](https://git.attodao.cc/AttODao/attos-nix-modules/wiki)を参照。
新しい利用側環境の作成手順は[Wiki](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/getting-started)を参照。

## 導入・適用方法（共通）

詳しい構成例とチェックリストは[Wikiの導入・適用方法](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/getting-started)を参照。

### 1. inputを固定し、入口を一度importする

利用側のflakeへcanonical URLを追加し、各NixOS構成で `nixosModules.default` を一度だけ読み込む。
`nixos.default` は同じ入口の別名で、両方のimportは不要。

```nix
# flake.nixのinputsへ追加（既存nixpkgs inputは保持）
inputs.shared.url =
  "git+https://git.attodao.cc/AttODao/attos-nix-modules.git?ref=main";

# outputsの引数にsharedを受け取り、各nixosSystemのmodulesへ追加
modules = [
  shared.nixosModules.default
  ./common.nix
  ./node-a.nix # 別の構成ではそのホスト用ファイル
];
```

利用側ルートの `common.nix` に共通の機能選択・ユーザー差分、`node-a.nix` 等に
ホスト固有の選択・標準設定を置ける。hardware configurationは各ホストからimportする。
機能別import、独自resolver、利用側のHM module importは不要。NixOSでない環境（Arch等のstandalone HM）は[standalone Home Manager](#standalone-home-manager)を使う。

remoteのHEADに依存しないよう、URLの `?ref=main` は省略しない。

moduleは通常package・HM・`attopkgs`ともホストの `pkgs` で構築する。
共有flakeが固定するnixpkgsは `packages` / `legacyPackages` 出力（`nix shell attos-nix-modules#claude-code` 等）専用。
利用側で重複を避ける場合は `shared.inputs.nixpkgs.follows = "nixpkgs";` を指定できる。
unfreeが必要ならホストの `nixpkgs.config.allowUnfreePredicate` 等で許可し、全許可を導入の必須条件にしない。
HMは共有flakeがrevision固定したraw source（`flake = false`）から読み込む。
別のHM input/importや `home-manager.inputs.nixpkgs.follows` は追加しない。

### 2. ユーザー・互換性・利用側の入力を残す

```nix
# common.nix（名前・stateVersionは利用側の既存値に置換）
{ pkgs, ... }:
{
  users.users.attodao.isNormalUser = true;
  users.users.attodao.shell = pkgs.zsh;
  modules.home-manager.users = [ "attodao" ];
  modules.zsh.enable = true;
  modules.foot.enable = true;

  system.stateVersion = "25.11"; # 既存値を保持。更新に合わせて上げない
  home-manager.users.attodao = {
    home.stateVersion = "25.11"; # HMの既存値を別に保持
    programs.foot.settings.main.font = "monospace:size=13";
  };
}
```

- `modules.home-manager.users` は既定 `[]`。ユーザーを作成せず、重複・未宣言ユーザーを拒否する。
  共通HM設定は標準 `home-manager.users` に直接追加したユーザーも含め、全HMユーザーへ適用される。
- ユーザー作成・shell・group/sudo・linger、hardware、保存先、機器/ネットワーク固有値は利用側の責務。
- secretsは復号後の `"/run/secrets/..."` のようなruntimeパス文字列を渡す。
  復号unitへの依存はそのunitが存在する場合だけ指定する（SOPSの既定はactivation script）。
- 通常の機能選択・共通入力は各moduleの公開 `modules.*` optionを優先する。
  公開APIで表さないホスト差分・ユーザーごとの差分は標準NixOS option / `home-manager.users.<name>` へ書く（上書き用escape hatch）。
- カーソル等の取得可能なassetsは利用側でURL/hashを固定する。壁紙・ゲーム資産・保存先も利用側で維持する。

## Home Managerの管理

- HMのsourceはmasterブランチ（HMのunstable）を追う。revisionは `flake.lock` で固定し、週次の `nix flake update` で進める。
- HMも利用ホストの `pkgs` を使用し、packageはNixOSユーザー環境へ導入する。
- ユーザー名・ホームディレクトリはNixOSのユーザー定義から導出する。
- HMの `home.stateVersion` は `mkDefault "26.05"`。既存ホストでは既存の値を上書き指定し、HM更新に連動して変更しない。
- `attopkgs` は共有側で利用ホストの `pkgs` から構築し、NixOS / HMへ渡す。
- 機能選択はNixOS側の `modules.*` に一本化する。standalone HMも同じ `modules.*` をHM側に書く（下記）。HM側に別のenableは持たない。
- `modules/home-manager/home.nix` が全HMユーザーへ共通helperを `config.lib.attos.*` で供給する。`mutableXdgConfigFiles`はappが書き換える設定（Fcitx5の`config`/`profile`、Solaarの`rules.yaml`/`config.yaml`）をstore symlinkでなく未存在時だけ0600でcopyし、`graphicalAppService`はGUI常駐app（Discord・OpenCloud・Kando）の`graphical-session.target`配下user serviceを生成する。生成するserviceと`fcitx5-daemon`に`Requisite=graphical-session.target`を設定し、ログアウト後の再起動でセッション外に起動しない。

ユーザー一覧に複数名を指定すると、固定メールアカウント・デバイス設定なども含め、
有効な機能の共通設定が全HMユーザーへ配布される。credential、secretの配置・権限は共有しない。

## standalone Home Manager

NixOSを使わない環境（Arch Linux上のstandalone HM等）では、`homeManager.<name>`（`flake.modules.homeManager.<name>`、別名`homeModules.<name>`）を読み、NixOSと同じ `modules.*` をHM側に書く。

```nix
# flake.nix（outputsの引数にattos-nix-modules・home-manager・nixpkgsを受け取る）
homeConfigurations.alice = home-manager.lib.homeManagerConfiguration {
  pkgs = import nixpkgs { system = "aarch64-linux"; };
  modules = [
    attos-nix-modules.modules.homeManager.foot # modules.foot.enable = mkDefault true
    attos-nix-modules.modules.homeManager.floorp
    (
      { lib, ... }:
      {
        home = {
          username = "alice";
          homeDirectory = "/home/alice";
          stateVersion = "26.05";
        };
        modules.floorp.vaultwardenUrl = "https://vault.example.org";
        modules.fcitx5.enable = lib.mkForce false; # 依存で有効になる機能を外す
      }
    )
  ];
};
```

- `homeManager.default` は全featureのHM設定を読むだけで何も有効にしない（`modules.<name>.enable` で選ぶ）。`homeManager.<name>` はdefaultに `modules.<name>.enable = mkDefault true` を足したもので、複数読んでもdefaultは一度だけ入る。
- 共有側はNixOS側のmodule（`modules/`）をNixOSなしで評価し、その結果を各 `home.nix` へ `osConfig` として渡す（`modules/home-manager/standalone.nix`）。依存の自動有効化・既定値・assertionはNixOSと同じに働く。NixOS側の設定（services・systemd・fonts・users等）は捨てられ、HMの設定だけが入る（system packageやserviceは利用側がpacman等で用意する）。
- `attopkgs` はHMの `pkgs` から作る。`osConfig`・`attopkgs` を `extraSpecialArgs` で渡さない。`home.stateVersion` は設定しないので利用側が書く。unfreeの許可は利用側の `pkgs`。
- 優先度は葉に書く（`modules.foo.enable = lib.mkForce false;`）。`modules` 全体への `mkForce` 等は効かない。宣言されていない `modules.*`（typo）はassertionで止まる。
- `hyprland`（`osConfig.programs.hyprland`）と`attos-mouse`（`osConfig.programs.uwsm`）は `home.nix` がNixOSのoptionを読むためstandaloneでは使えない（それらを有効にする機能も同じ）。NixOS専用の機能（scopeがNixOSだけのもの）は有効にしても何も入らない。

## 構造

```text
flake.nix                   flake-partsで出力を組み立てる
flake.lock
modules/
  default.nix               modules/直下の全dirを静的import（dir一覧から。登録不要）
  home-manager/default.nix  HMユーザー一覧・共通HM設定・package引数
  home-manager/home.nix     全HMユーザー共通のhelper（`config.lib.attos.*`）
  home-manager/standalone.nix  standalone HM用の入口（`homeManager.default`）
  thunderbird/
    default.nix             公開option・依存・両scopeの接続
    home.nix                HM設定
    nixos.nix               NixOS設定
  <feature>/
    default.nix
    home.nix                必要な場合のみ
    nixos.nix               必要な場合のみ
    <assets>                付随するscript・desktop entry・palette等
packages/
  default.nix               by-nameの自動登録と外部source input
  by-name/<2文字>/<name>/package.nix  nixpkgsと同じshard構成
tests/
  default.nix               評価だけのmodule test（flake checks）
  fixtures.nix              有効時に必須のoptionへ入れるtest用の値
workbench/                  作業dir（nix-setup）のdevenv・AGENTS.md・setup.sh
.forgejo/
  consumers                 CIで評価する利用側repoの一覧
  known-warnings            CIが許す評価warning（出どころのcomment付き）
  workflows/                pr-check（PRの評価）、docs（wikiのoption表）
```

flake出力: `nixosModules.default`（別名 `nixos.default`、`modules.nixos.default`）、`modules.homeManager.{default,<name>}`（別名 `homeModules`）、`overlays.default`、`attopkgs`、`packages` / `legacyPackages`（x86_64-linux）、`formatter`（nixfmt。`nix fmt -- <files>`）、`checks`（下記の検証）。

公開option・module間の依存は各機能の `default.nix` に置く。
`home.nix` / `nixos.nix` は実設定を担当し、HM側は `osConfig.modules.<feature>` を参照する。
importをenableから組み立てず、設定を条件付きで適用する。`modules/default.nix` はdir一覧をそのままimportするだけで、独自のfeature探索・依存resolverは使わない。

## 機能と依存

全機能のenableは既定false。

| 機能 | 設定するscope | 自動有効化する依存 |
| --- | --- | --- |
| thunderbird | NixOS + HM | EDS・GNOME Keyring |
| fonts | NixOS | — |
| zsh | NixOS + HM | Starship同梱（gruvbox-rainbow presetはrepoへコピー済み。評価はpackageを読まない） |
| hyprland | NixOS + HM | Noctalia・Fcitx5・Foot・Yazi・userDirs（FootからFonts）。sessionは`Hyprland (uwsm-managed)`のみ |
| greeter | NixOS | Hyprland |
| attos-mouse | NixOS + HM | Logitech hidraw uaccess（Solaarとは排他） |
| attos-deck | NixOS | —（Stream Deck MK.2のsystem service・udev・専用group。`agent.enable`はsystemctl agentのsocket） |
| hypermonitor | NixOS | —（公開サービス種類。HyperMonitorのserverとWeb UI、専用user。サービス一覧は`modules.service-catalog`から生成） |
| hypermonitor-bridge | NixOS | —（HyperMonitorのbridge。朝のBrief、Kanban・cronの集計とHermesのイベントをserverのingest listenerへ送り、dashboardからの回答・カードの再開をHermesのCLIで行う） |
| attotube | NixOS | —（公開サービス種類。AttOTubeのserverとWeb UI、yt-dlp・更新版用のPython・ffmpeg・deno。手動のytdl-subからの移行unit） |
| hypermonitor-power | NixOS | —（HyperMonitorがagent経由でstartするsuspend・poweroffのunitと、attos-jobsの状態のhost-report横への公開） |
| solaar | NixOS + HM | Noctalia、HM側にKando同梱 |
| pipeasio | NixOS + HM | PipeWire・Steam（`programs.steam.package`へWINEDLLPATH付きSteamを既定値として渡す） |
| pipewire | NixOS | rtkit・ALSA・Pulse |
| scarlett-driver | NixOS + HM | PipeWire（Scarlett Solo 4th GenのCLI・GUIとgraphical session上の状態保存daemon） |
| opencloud-client | NixOS + HM | — |
| immich-client | HM | —（`immich upload --watch`のuser service。認証は`immich login`で行う） |
| login-pin | NixOS | — |
| desktop-theme | HM | Fcitx5・標準HM Qt/qt6ct設定 |
| steam | NixOS + HM | Yazi（FootからFonts） |
| limine | NixOS | — |
| atcoder-go | HM | Zsh、Go・direnv・AtCoder CLI/oj/aclogin・project scaffold同梱 |
| zed | HM | —（claude-code有効時はClaude AgentにNixのclaudeを使用） |
| discord | HM | Fcitx5 |
| hermes-desktop | HM | —（remote専用。dashboard URLまたはSSH接続先） |
| foot | HM | Fonts |
| yazi | HM | Foot（FootからFonts） |
| ssh | NixOS + HM | client: —、`server.enable`: localhost限定OpenSSH |
| paseo | HM | Pi（claude-code有効時はClaude provider） |
| ccpocket | HM | —（CC Pocket Bridgeのuser service。agentはユーザーprofileのclaude/codexとSDK同梱のClaude Code） |
| hermes | NixOS | —（native systemd、sandboxは既定有効。devenv・nixを同梱） |
| bot-screen-host | NixOS | —（Hermes Bot Screenをssh terminal backendで受けるhost用のpackage・font。`hermes.botDesktop`も同じlistを使う） |
| karakeep | NixOS | —（native services.karakeep・Meilisearch・Chromium） |
| attos-hoyo-dashboard | NixOS | Docker |
| forgejo / immich / vaultwarden / opencloud | NixOS | —（native `services.<name>`。Forgejo・ImmichはローカルPostgreSQL） |
| searxng | NixOS | —（native `services.searx`） |
| attic | NixOS | —（native `services.atticd`のNix binary cache。静的account `atticd`、`dataDir`にSQLiteとNAR chunk。公開registryでは既定`private = true`） |
| strata | NixOS | Docker（digest固定のAMD image、greeter sessionまたはデスクトップの`strata-headless start`でon-demand起動するAPI・モデル別unit・polkit）。`wake.enable`でgateway（Traefik host）に`strata-wake-gate`、ownerに`strata-wake-control`を置き、POSTで起動（WoL）・自動起動分のidle停止。`POST /_strata-wake/wake` でStrataを起動せずownerだけを起こし、最後の呼び出しから`idleMinutes`の間は電源を切らない（他のclient、Hermes Bot Screen用）。 |
| jellyfin | NixOS | 公開配置で`mediaDir`があるときだけytdl-sub（native `services.jellyfin`） |
| ollama | NixOS | `webui`時のみDocker、公開配置時はOpen Terminalも |
| groupware | NixOS | 同じhostのMailserver |
| mcsmanager / mailserver / headscale / code-server | NixOS | —（headscaleはnative `services.headscale`） |
| public-services（公開サーバー） | NixOS、Paseo・CC PocketはHM | サービス別。下記と[公開サービスAPI](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-public-services)を参照 |
| traefik | NixOS | —（native `services.traefik`） |
| docker / dns / cloudflare-ddns / cloudflare-public-cnames / openssh | NixOS | — |
| heavy | NixOS | —（`heavy run -- <command>`: host単位の直列化・MemoryHigh/MemoryMax付きscope・oom_score_adj 1000。`remotes`の最初に届くhostへ作業dirを写して実行。独自option `memoryHigh`・`memoryMax`・`remotes`・`pruneAfterDays`。remote側にもmoduleが要る。受け側で写しを`pruneAfterDays`日（既定14、0で無効）使われなければ日次のuser timer `heavy-prune`が消す） |
| shutdown-hold | NixOS | — |
| attos-jobs | NixOS（`noctalia.enable`でHMのNoctalia設定にも） | —（他hostが動かす作業の一覧・停止・受付停止。root agent・status file・group制限のsocket。heavy・Docker・Strataが有効ならその情報も使う） |
| ytdl-sub | NixOS | —（native `services.ytdl-sub.instances`）。HMユーザーなしでも利用可能 |
| open-terminal / forgejo-actions-runner / incus | NixOS | サービス別。HMユーザーなしでも利用可能 |
| noctalia | HM | `screenRecorder.enable`かつ`source != "portal"`のとき`programs.gpu-screen-recorder`（既定値）。任意のHeadroom・systemd unit launcher・W Engine。W Engineはlinux-wallpaperengine・util-linux・procpsを同梱 |
| amazon-music | HM | —（Wine。Windows版をユーザーごとのWine prefixへ初回起動時に導入） |
| open-deck-desktop | HM（`binfmt`時NixOS） | —（`binfmt`時のみAppImage binfmt） |
| fcitx5 / floorp / pandora-launcher / pcmanfm / userDirs / vscode / linux-wallpaperengine | HM | —（pcmanfmの`inode/directory`既定はyazi無効時のみ。両方有効ならYaziが既定） |
| pi | HM | skills |
| claude-code | HM | skills、context-mode MCP同梱 |
| skills | HM | —（Pi・Claude Code共通のagent skill。有効なagentへだけ導入） |

依存先を通常代入でfalseにすると競合する。

Hyprlandの既定packageは通常の`Hyprland` sessionのentry（`hyprland.desktop`）に`NoDisplay=true`を付けてgreeterに出さず、`Hyprland (uwsm-managed)`だけを選択肢にする。UWSM sessionはこのentryをIDで参照して起動するため、entry自体は消さない（uwsmは`Hidden`のentryを拒否する）。標準`programs.hyprland.package`を置換した場合のsession管理は利用側の責任。

### enable以外の独自option

デスクトップ・非公開機能はNixOS側の `modules.<feature>`、公開サーバーは
`modules.public-services.<FQDN>.<service>` に指定する。
独自入力は現行ホスト差と、秘密path・保存先・機器/ネットワーク・identity等のconsumer必須入力に限定し、固定値や標準optionの汎用passthroughは公開しない。

- `hyprland.{settings,neowall.enable,lidSwitch.enable}`: 共通Lua設定・壁紙shader起動・蓋イベント。`settings`は共有既定値へ再帰的に上書きし、listは置換する（`window_rule`は共有既定rule（idle inhibit・float）へ追加し、Solaarのruleとも結合）。全HMユーザーへ調整可能な既定値として適用し、ユーザー別の標準HM設定で上書きできる。monitor配置は`settings.monitor`へ書く。listは既定を置換するため、各monitorに`scale`も明示する。Moonlightの全画面HDR切替は`settings.window_rule = [ { match.class = "^com[.]moonlight_stream[.]Moonlight$"; no_auto_hdr = true; } ];`で抑止できる。詳細は[Hyprland](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-hyprland)。
- `strata.{flavor,dataDir,models,context,apiKeyFile,user}`（公開`public-services.<FQDN>.strata`と共通）: DockerによるAPI専用機能。`models`の要素は文字列（Strata既定familyの`MODEL`）または`{ family; model; settings; }`（`FAMILY`も渡す。Qwen4-35B-A3Bなど。`settings`は`STRATA_SET`として渡すengine設定で、例`[ "vram-reserve=2048" ]`）で、1要素1unit。ローカル配置時はGPU flavor・保存先・root:root 0400の秘密file・既存accountが必須。単独時は127.0.0.1:8080。boot時には起動せず、`Strata (API only)`でモデルを選択する。greeter・GPU設定・電源キー用の`input` groupは利用側が用意する。containerは`user`の権限で動く。デスクトップの`strata-headless start [モデル名|番号]`でも起動でき、Servingまで待つ（`--no-wait`で即座に戻る）。startは設定userのlocalかつactiveなsessionだけ、stopはSSHからも許可する。`strata-headless status`はreadinessも表示する。デスクトップではcompositorやアプリとVRAMを共有する。Dockerのport publishはhost firewallを迂回するため到達性を別途制限する。詳細は[Strata](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-strata)。 `POST /_strata-wake/wake` でStrataを起動せずownerだけを起こし、最後の呼び出しから`idleMinutes`の間は電源を切らない（他のclient、Hermes Bot Screen用）。
- `greeter.{cursor,output,defaultUser}`: cursor archiveは既定`desktop-theme.cursor`で、有効時に非null必須。theme名/sizeは`desktop-theme.{cursorName,cursorSize}`に従う。outputは既定null。`defaultUser`（既定null）はgreeterで事前選択するaccountで、nullならuser欄は空のまま。
- `login-pin.{user,pinDatabaseFile}`: 有効時にどちらも必須。`user`はPINでログインできる唯一のaccount（他のuserはPIN promptを通らずpasswordで認証）。`pinDatabaseFile`はpam_userdbのDB（`.db`で終わる絶対runtime path）。`/etc/security/login-pin/pins.db`を指定した場合だけhost管理となり、`set-login-pin`コマンドを導入してrootがそこへ書く。別pathは復号済みsecretなど利用側が供給する読み取り専用DB。greetd/loginのPAMには`pam_faillock`（5回失敗で300秒lock、成功で解除）と`pam_faildelay`（3秒）を入れる。PIN ruleはNixOSが挿入する早期pam_unix（gnome-keyring・zfs・`failDelay`などが有効なときの`unix-early`）より前に置き、最初のpromptでPINかpasswordのどちらか1回の入力でログインできる（PINが一致すればそこで認証完了、不一致なら同じ入力をpasswordとしてpam_unixが再利用）。PINでログインしたときはgnome-keyringはpasswordで解錠されない。標準`failDelay`は使わない（同じ早期pam_unixを追加するだけで順序を制御できないため）。
- `thunderbird.{profile,accounts}`: `profile`（既定`default`）は全HMユーザーに作る既定profile名。`accounts`（既定`{}`）はHMの`accounts.email.accounts`と同じ形のattrsで、全HMユーザーへ`thunderbird.enable = true`既定で適用する。1件以上宣言するときは1件だけ`primary = true`にする。address・server・表示名などの個人識別情報は利用側に置き、認証情報は各ユーザーのprofileに残る。
- `floorp.defaultPreferences`: enterprise policyが設定できないpref（bool・int・str）をautoconfigの`defaultPref`で渡す。既定はパスワードSync無効・マウスジェスチャー有効で、ユーザーは変更可能。利用側の定義は既定集合全体を置き換える。
- `floorp.{vaultwardenUrl,extensions}`: `vaultwardenUrl`（既定null）はBitwarden拡張のself-hosted server presetで、nullなら拡張の環境設定を出さない。`extensions`（拡張ID→install URL、既定は同梱の一覧）はpolicyで`normal_installed`として導入し、ユーザーは無効化できる。利用側の定義は既定一覧全体を置き換える。共有の`programs.floorp.policies`は各leafが`mkDefault`で、`home-manager.users.<name>`から`mkForce`なしに一部だけ上書きできる。
- `opencloud-client.serverUrl`: 有効時必須。clientのaccount wizardに事前入力するserver URL。
- `noctalia.{dock.pinned,location.address,calendar.accounts,screenRecorder,idle,headroom.enable,systemdUnits.enable,tailscale.enable,wallpaperEngine}`: locationは既定null、CalDAV account集合は既定 `{}`。録画は既定無効、`source = "portal"` / `codec = "h264"`。`idle.{lockAfter,screenOffAfter,suspendAfter}`は各nullまたは正整数（秒）、既定nullはbehaviorを生成しない。Headroom・systemdUnits・tailscale・wallpaperEngineは各既定無効。`tailscale`はbarにcommunity plugin `davemhammer/tailscale`（状態・peer・exit node・route切替）を置き、`services.tailscale`必須。設定変更にはuserをtailscaledのoperator（`--operator`）にする必要がある（consumer）。壁紙の割り当て・再生設定はW Engineのpanelがstate（`data.json`）として持ち、宣言しない。旧`modules.linux-wallpaperengine`とは同時有効化不可。community pluginの取得・手動更新はNoctaliaが行い、自動更新はofficialのみ。accountのpasswordはruntime `passwordFile` で渡す。launcherはfloating、polkit agent・blur付きlockscreen・MRU switcher・左上launcher hot cornerを既定で有効にする。共通入力と共有の`programs.noctalia.settings`は各leafが`mkDefault`で、`home-manager.users.<name>`から`mkForce`なしに一部だけ上書きできる（listは置換）。詳細は[Noctalia](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-noctalia)。
- `attos-mouse.settings`: 既定 `{ }` のTOML設定。共有のuwsm wrapper・static CJK font・GTK icon theme・Everforest色へ再帰mergeし、listは置換する。device・menu定義は利用側が所有する。build時に`check-config`で検証し、daemonがinotifyで再読込する。`modules.solaar.enable`とは同じbuttonをdivertするため排他。Wayland/Hyprland・MX Master 4向け。
- `attos-deck.{settings,credentials,agent}`: `settings`（既定`{ }`）はattos-deckの`config.toml`。共有既定（`time.timeZone`のtimezone、state `/var/lib/attos-deck`、ssh client・鍵、static CJK font）へ再帰mergeし、listは置換する。host・agent・取得元・home keyは利用側が所有し、build時に`check-config`で検証する。`credentials`（名前→runtime path、既定`{ }`）は`LoadCredential`で渡し、settingsからは`/run/credentials/attos-deck.service/<名前>`で参照する。serviceは`DynamicUser`で、Stream Deck（`0fd9:0080`）のhidrawをudevで`attos-deck-hid` groupへ渡す。SSH鍵は初回起動時にstateへ生成し、公開鍵をjournalへ出す。`agent.{enable,socketGroup,settings}`は許可したsystemctl操作だけを行うroot agent（`/run/attos-deck-agent.sock`、`Accept=yes`）。`socketGroup`は利用側の既存groupで有効時必須、同じhostのdeckは自動で参加する。遠隔のdeckは利用側が作るSSH account（このgroup所属、鍵は`restrict,command="/run/current-system/sw/bin/attos-deck-agent ssh"`）経由で使う。`agent.settings`の既定は`restart_failed = true`・`deny = ["sshd.service" "attos-deck-agent.socket"]`で、`units.<unit>.allow`に許可する操作を書く。詳細は[attos-deck](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-attos-deck)。
- `solaar.deviceConfig`: 既定nullのpath。Solaarの`config.yaml`（デバイスserial・unit ID・設定値）を全HMユーザーの`~/.config/solaar/`へ未存在時だけ配置する。nullならSolaarが初回起動時に作る。rules.yamlも同じく未存在時だけ配置し、既存ファイルはSolaarの変更を保持する（共有既定を受け直すにはファイルを削除する）。デバイス識別子は利用側が持つ。
- `scarlett-driver.settings`: 既定 `{ }` のdaemon `config.toml`（`apply_on_connect`・`apply_phantom`・`autosave`・`card`・`[pipewire]`・`[filter]`）。空ならdaemonの既定値を使う。build時に`check-config`で検証し、変更時はdaemonを再起動する。daemonは接続時に保存済みの機器状態を戻し、変更を自動保存する。機器のserial・入力node名など機器固有の値は利用側が持つ。firmware fileは同梱しない。詳細は[scarlett-driver](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-scarlett-driver)。
- `pipewire.{alsaDevices,loopbacks}`: 既定 `{}` / `[]`。型付き機器調整・loopback定義を共有設定へ変換し、device/node identityとlatency校正値はconsumerが渡す。
- `limine.quietBoot`: 既定true。Plymouth・quiet kernel/console設定と、kernel引数によるsystemd initrdの状態表示制御を追加する。falseではこれらを適用しない。kernel/GPUの選択はconsumer。
- `limine.splashImage`: 既定nullの画像path。指定時は黒背景・中央配置、最大960x360の汎用 `centered-logo` Plymouth themeを構築する。未指定時はupstream themeを維持。
- `desktop-theme.{cursor,cursorName,cursorSize}`: archiveは既定null、nameは`Custom-Cursors`、sizeは48。指定時は共有 `custom-cursors` が全HMユーザー向けに `Custom-Cursors` を生成する。
- `steam.firewall.{remotePlay,dedicatedServer,localNetworkGameTransfers}`: 各既定false。必要な開放をconsumerが選択する。Steam enableだけでこれらのportは開かない。
- `home-manager.backupFileExtension`: nullまたは非空文字列、既定null。標準HMの既存ファイルbackup suffixへ転送する。
- `open-deck-desktop.binfmt`: 既定false。Open-Deck有効時だけ`programs.appimage`をbinfmt付きで有効化する（他のAppImage用。Open-Deck自体はappimageToolsで包装済み）。
- `paseo.{hostname,environmentFile,relay.enable}`: 単独時のhostnameは既定`localhost`。公開時は登録FQDNを継承する。environmentFile未指定は各ユーザーの `~/paseo/daemon.env`。`relay.enable`（既定false）はPaseo relayを有効にし、local listenerの外からdaemonへ到達できるようにする。既存の固定ポート127.0.0.1:6767を維持するため、複数ユーザーでのdaemon同時起動は競合する。
- `ccpocket.{port,allowClaudeOAuth,environmentFile}`（公開 `public-services.<FQDN>.ccpocket` と共通）: 単独利用は127.0.0.1、公開時は同じhostnameの`ssh.address`でlistenし、起動時のURL・QRに`ws://<FQDN>:<port>`を出す。bridgeはTLSなしの平文ws://で話すため、listen addressと登録hostnameはprivate DNS/VPN network内からだけ到達できるものに限る。公開recordは同じhostnameのssh登録が必須（local DNSはssh.addressを返す）で、`private`は既定true。portは既定8765（firewallはconsumerが開ける）。`allowClaudeOAuth`（既定false）はAPI keyの代わりにClaude Codeのログインを使う`BRIDGE_ALLOW_CLAUDE_OAUTH=1`を設定する（upstreamが規約上の不確実性を明記した明示opt-in）。environmentFile未指定は各ユーザーの `~/.ccpocket/bridge.env`。fileが無ければ起動せず、`BRIDGE_API_KEY`が空なら起動を拒否する。`ANTHROPIC_API_KEY`もこのfileへ書く。API keyをjournalへ出さないためQR・deep linkにtokenを含めない（appでAPI keyを入力する）。固定portのため複数HMユーザーは拒否する。
- `userDirs.dataDirectory`: 既定nullで各ユーザーのHOMEへ追従する。指定時は `"/mnt/data"` のような引用符付きの絶対パス文字列を使う。実データをstoreへ取り込まないようNixのパスリテラルは拒否する。
- `linux-wallpaperengine.wallpapers`: opt-inで残す旧user service。monitor / wallpaperのリスト、scalingの既定はfill。Noctaliaから操作する場合は`noctalia.wallpaperEngine`を選び、両moduleは同時有効化しない。assetsやユーザーごとの調整は利用側で管理する。
- `bot-screen-host.enable`: SSH terminal backendの受け側でBot Screen用package（TigerVNC・Xfce core・cua-driver・VirtualGL）とDejaVu・Noto CJK fontを導入する。既定false。
- `shutdown-hold.{enable,maxDelay}`: 既定false・`"12h"`。remote user sessionがある間だけlogindのdelay inhibitorを取り、shutdown要求後はlocal sessionを終了してdesktopを開いたままにしない。`localSessionGrace`（既定0秒）はshutdown要求からlocal sessionを終了するまでの猶予で、その間にattos-jobsのpanelで作業を止めるか待つかを選べる。`cancelOnLocalLogin`（既定true）は、待っている間に新しいlocal sessionが始まったら（終了させた後の再ログイン等）、待っているshutdownを取り消す（logindに直接の取り消しが無いため、dry-runのscheduled shutdownを予約してすぐ`CancelScheduledShutdown`し、保留中の操作ごと消す）。`maxDelay`は`InhibitDelayMaxSec`で、sleep前のscreen locker等ほかのdelay inhibitorにも効く。reboot・`systemctl poweroff`等logind経由すべてが対象で、`--force`等logindを通さない操作は対象外。
- `attos-jobs.{enable,socketGroup,units,pauseUnits,originNames,noctalia.enable}`: 他hostがこのhostで動かしている作業（heavy job・Forgejo ActionsのjobのDocker container・remote login session・`units`のうち稼働中のもの）をroot agent（`attos-jobs-agent.service`）が5秒ごとに集め、誰でも読める`/run/attos-jobs/status.json`へ書く（`localSessions`にはclosingでないlocal user session（機械の前のlogin）も入る。作業ではないので停止の対象ではない）。`attos-jobs list`で一覧、`stop ID…`/`stop --all`で停止（heavyはjobのscopeへSIGTERM→10秒後にcgroup.kill、CIは`docker stop`でrunnerはjobを失敗として報告、sessionは`loginctl terminate-session`（切断済みで`closing`のsessionはlogindが無視するため、残ったscopeを`systemctl stop`）、unitは`systemctl stop`）、`pause`/`resume`で受付停止（heavyの`/run/heavy/paused`を置いて新しいjobを断り、`pauseUnits`（既定はForgejo runnerが有効なら`forgejo-runner-default.service`。止めると実行中のCI jobは中断され、新しいjobは別のrunnerが拾う）を止める。rebootで解除）、`leave`でshutdown待ちの間にlocal sessionを先に終える。`socketGroup`は利用側の既存groupで有効時必須、停止・受付停止はそのmemberだけができる。`units`（既定`[]`）はstrata moduleがmodel unitを足す。`originNames`（既定`{}`）はremote addressの表示名。`noctalia.enable`（既定false、modules.noctaliaが必要）はNoctaliaのpath source `attos`にplugin `attos/jobs`を置き、barの右端に常にglyph（作業が無ければ薄く、あれば件数）、panelに一覧・停止・受付停止を出し、shutdownがremote作業を待ち始めたらpanelを開く。Noctaliaの既定plugin source（official・community）も明示的に並べる。詳細は[attos-jobs](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-attos-jobs)。

`desktop-theme.cursor` がnullの場合は各HMユーザーの標準 `home.pointerCursor.package` が必須。
archiveのURL/hash・licenseはconsumerに残す。
カーソル名/サイズは公開APIへ指定し、共有側がGTK・Xresources・Hyprcursor・systemd user session環境へ反映する。Hyprland・user serviceはsession環境を継承する。
Limineの画像素材、kernel・GPU・mitigationはホストが選択し、汎用Plymouth実装は共有側に置く。
Hyprlandのスクリーンショット3種（領域・注釈・フォーカス中monitor全体）とAlt+TabはNoctaliaへ送る。保存先（Pictures配下のScreenshots）はNoctaliaが保存時に作成する（`.keep`不要）。全windowにfullscreen時のidle inhibit ruleを追加し、consumer・Solaarのruleと結合する。既定で全windowの枠線4px（フォーカスは色で区別）・ダイアログ/portal/PiPのfloat rule・カーソル自動非表示を設定する。`settings.config.general.layout = "scrolling"`のときだけscrolling用キー（列幅・列入替・列への出し入れ・中央寄せ・テープ内focus）と3本指scroll_move/4本指workspaceを入れる。Noctaliaの壁紙はneowall・標準HM linux-wallpaperengine service・W Engineが有効なら既定で無効にし、background surfaceの二重描画を避ける。電源キー（`lidSwitch.enable`では蓋も）はlogindでは無視し（既定値）、Hyprlandのbindで扱う。logind.confが変わるとlogindをreloadする。
AtCoder Goは`modules.atcoder-go`で有効化し、project scaffold（devenv・CLI source・template）と統合CLI `atcoder-go`（init/sync/version/new/test/submit/snippet/login）をmoduleに同梱する。`atcoder-go.devenv.enable`（既定true）でdevenvの導入、`atcoder-go.projectGoPackage`（既定`pkgs.go`）でscaffold使用時に`atcoder-go`が使うGoを選ぶ。scaffoldなしでは各ユーザーの`programs.go.package`を使う。Go・direnv（nix-direnv）は標準HMの`programs.go`・`programs.direnv`へ既定値として入れる。`projectAssets`は既定`./assets`、独自scaffoldへの上書きも可能、null時はscaffoldせず、init/syncはgo.modを記録どおりに使う。認証は配布しない。
`hermes-desktop.{url,ssh}`はHermes Desktopの初期接続先で、有効時はちょうど一方を指定する。`url`はdashboard URL、`ssh`は`user@host[:port]`で、ユーザーのSSH鍵を使い接続先でapp専用dashboardを起動する。connection.jsonが無い場合だけ書き、認証・既存接続registryは管理しない。`hermes-desktop.plugins.<id>`（既定`{ }`）はDesktop plugin（未compileのESM `plugin.js`）を`~/.hermes/desktop-plugins/<id>/plugin.js`に置く。remote接続でもappはlocalのこのdirだけからpluginを読み、pluginの`plugin_api.py`は接続先のHermesに置く。
`immich-client.watchDirectories`は起動時に再帰uploadし、以後監視するディレクトリで、既定nullは各ユーザーのXDG Pictures（`xdg.userDirs.pictures`）を使う。user serviceは`~/.config/immich/auth.yml`（`immich login <url> <api-key>`で作成）がある場合だけ起動し、認証情報は管理しない。
`zed.installEditor`も公開入力を使う。Discord・Zed・VS Codeの設定とpackageは標準HMの`programs.discord`・`programs.zed-editor`・`programs.vscode`で上書きする。SSH接続先専用ホストは`zed.installEditor = false`でZed本体を入れずsettings.jsonだけを管理する。
`claude-code.contextMode.enable`（既定true）でcontext-mode MCP server（`context-mode server --agent claude-code`）を選ぶ。`claude-code.lsp.{nixd,rust-analyzer,gopls}.enable`（各既定false）でホストpkgsのlanguage serverをClaude CodeのLSPへ登録する。packageは`attopkgs.claude-code`（sadjow/claude-code-nixをrevision/hash固定）。claude-code/context-modeのunfree許可は利用側、settings.json・認証・履歴は管理しない。
`skills.<name>.enable`（各既定true）でPi・Claude Code共通のskillを個別選択する。skillごとの取得元と対応agentは`modules/skills/catalog.nix`、取得repoの固定は`modules/skills/sources.nix`に置く。pi-mermaid-studio（Pi tool依存）・find-skills（npxでNix管理外へ追加）・ctx-upgrade（Nix管理installの書換え）はPiだけへ導入する。skillの`source`はagentごとのattrsetにもでき、context-modeのskillはPiへPi tool用の写し、Claude CodeへMCP tool用の写しを入れる。
`openssh.{settings,listenAddresses,startWhenNeeded,openFirewall,waitForNetwork}`はserver policyとlistener順序を選択する。listener/socket/firewallの未指定値はnative設定に追従し、明示した値だけを転送する。

サーバーの入力・運用条件は
[Wikiの公開サービスAPI](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-public-services)と各moduleページに記載する。

### SSH client

`modules.ssh.enable = true;` で、全HMユーザーへ共通接続先を設定する。
`attofort` / `attobox` / `git` / `github` を利用でき、
Gitは `git.attodao.cc`、GitHubは `github.com` でも同じ設定を使う。
接続先・ユーザー名は [modules/ssh/home.nix](modules/ssh/home.nix) を参照。
鍵は各ユーザーの `~/.ssh/id_ed25519` を参照するだけで、配布・生成しない。

有効な公開SSH登録のFQDN・`user`もclient設定へ反映する。追加設定は登録済みユーザーの標準HMへ書き、共通の既定値を通常代入で変更できる。

```nix
{
  modules.ssh.enable = true;
  home-manager.users.alice.programs.ssh.settings = {
    extra = {
      HostName = "extra.example.org";
      User = "operator";
      Port = 2222;
    };
    attofort.User = "operator";
    git.IdentityFile = "~/.ssh/git_key";
  };
}
```

共通設定は接続多重化・keepalive・`StrictHostKeyChecking accept-new` を使用する。
初回のhost keyは自動登録するが、変更されたkeyは拒否する。
OpenSSHのowner check対策として、生成したconfigをactivationでユーザー所有の実ファイル（0600）に配置し、
NixOSの `programs.ssh.systemd-ssh-proxy.enable` は既定falseにする。
`~/.ssh/config` の手編集は次回activationで置き換わる。
鍵・known_hostsは管理せず、sshd・firewall・認証policyも変更しない。

## ホスト状態レポート（NixOS）

`modules.host-report.enable` はrootのtimerで15分ごとにホスト状態とjournalの認証兆候を集計し、
`/var/lib/host-report/<host>.json` をatomic更新する（生ログ・秘密鍵・sudo引数は出力しない）。
`readerGroup`（既定null）は既存の閲覧group、`onCalendar` は収集時刻。
`publish.{enable,address,port}` は自ホストJSONだけの静的HTTP配信（既定無効、address必須、port 9180）。
`fetch.<host>.url` は信頼する内部link上の他ホストのJSONをrootで取得する。firewallは利用側で限定する。
`alert.{enable,to,from,sendmail,repeatInterval,staleAfter,authFailures,diskPercent,smartPercentageUsed,diskWritesPerDayGB,certificateDays}` はsendmailによる
新規・継続・解消通知（既定無効、宛先必須、間隔86400秒・鮮度3600秒・認証失敗20件/run・disk 90%）。
SMARTは`smartctl --scan-open`で見つけたdevice（SATAは`-d sat`、開けなかったdeviceも含む）について、model・温度・稼働時間・exit statusの意味、NVMeのcritical_warningとビットの意味・percentage_used・spare・累積書込bytes・media errors、ATAの主要raw属性を保存する（serialは含めない）。
失敗通知には具体的なSMART値を含める。`alert.smartPercentageUsed` は既定80（1–255、nullで無効）、NVMeの寿命使用率が以上なら `smart-wear/<device>`、spareがthreshold+10ポイント以下でも警告する。
`disk_writes` は実ディスクの書込量、`swap_io` はpswpin/pswpoutを直近24時間のbytesで記録する。
`alert.diskWritesPerDayGB` は正整数またはnull（既定null=無効、decimal GB）。24時間分の履歴が揃い、観測した書込量が超過すると `disk-writes/<device>` を通知する。
再起動・カウンタ減少の区間は破棄し、履歴不足時は通知しない。24時間境界をまたぐ区間を含めず外挿もしないため、`observed_seconds` と `window_complete` を併記する。schemaは1のまま、新fieldを持たないpeerも読み取れる。
`certificates`（既定は空）は `host:port` の一覧で、収集のたびにTLS証明書を検証付きで読み、期限 `not_after` と残り日数 `days_left` を `certificates` に記録する（最初からTLSのportのみ、STARTTLSは不可。そのhostから届く名前を書く）。
残りが `alert.certificateDays`（既定20日。ACMEの更新は期限の約30日前なので、更新が約10日失敗し続けている状態）未満、または検証に失敗（期限切れ・名前不一致・未信頼の発行者）すると `cert/<host:port>` を通知し、メールに期限と残り日数を書く。接続できない場合は1回再試行し、それでも失敗すれば証明書の問題ではなく収集エラーにする。
`logChecks.<name>.{units,pattern,ipPattern,failure,alertWindow}` は有効なnative serviceだけに追加するjournal checkの調整入力。
`alertWindow`（秒、既定null）を設定したcheckは1件の一致で `log/<name>` を通知し、一致した文（名前付きgroup `error`、300文字まで）を `log_alerts` とメールに含める。その秒数のあいだ新しい一致が無ければ解消する。
`modules.traefik.enable` のhostには `traefikAcme` が既定で入り、TraefikがINFOで記録するACMEの失敗（`Error renewing ACME certificate` / `Unable to obtain ACME certificate`）を検出する。Traefikの再試行は24時間ごとなので、解消と再通知を繰り返さないよう窓は48時間。
SSH成功・sudo・Fail2banは認証失敗とは別集計。直近24時間の件数と前回cursorをroot専用stateに保持する。
閲覧側の管理権限・ネットワーク制限は緩めない。[Wiki](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-host-report)参照。

## サーバー機能

公開サービスは、enableを含む独自設定を一つのnamespaceへ集約する。

```nix
modules.public-services."vault.example.org".vaultwarden = {
  enable = true;
  host = "service-host";
  backendUrl = "http://10.0.0.2:8000";
  dataDir = "/srv/vaultwarden";
  environmentFile = "/run/secrets/vaultwarden.env";
};
```

対応サービス: `attic`, `forgejo`, `immich`, `karakeep`, `vaultwarden`, `opencloud`, `mcsmanager`,
`jellyfin`, `ollama`（任意のOpen WebUIを同梱）, `searxng`, `attos-hoyo-dashboard`, `mailserver`, `groupware`, `headscale`,
`paseo`, `ccpocket`, `ssh`, `code-server`, `hermes`, `strata`, `hypermonitor`, `attotube`。
DNS・公開CNAME・Traefikはこのnamespaceから導出し、consumerの `public-hosts.nix` をimportしない。
`deploy = false` はendpoint登録のみで、local unit・秘密・保存先を要求しない。
HTTPサービスは有効時に `backendUrl = "http://<address>:<port>"`（port明示）が必須。gatewayのupstreamであり、Dockerサービスの所有OSはcontainerをこのaddress:portへpublishする。native service（Forgejo・Immich・Vaultwarden・OpenCloud・Jellyfin・SearXNG・Karakeep・Attic）はこのaddress:portでlistenし、`127.x`以外ならfirewallをこの宛先address・portだけ開ける。
通常は `private = false`（SSH endpoint、Attic、MCSManager・Hermesの管理面は既定true）。`private` はサービスごとの指定で、そのサービスのgateway HTTP/TCP routeをallowlist制限する。同じhostnameでpublicとprivateのサービスを併用でき（例: mailserverを公開したまま `groupware` のWebだけprivate）、公開CNAMEからは有効なサービスがすべてprivateのhostnameだけを除外する。

`public-services.<FQDN>.<service>.privateExtraNetworks`（非空文字列のlist、既定`[]`）は、そのprivate HTTP routeだけに`modules.traefik.privateNetworks`からの追加許可を与える。非空なら`private = true`必須。TCP/UDPやstandaloneには適用せず、firewall・routing・認証も変更しない。

Forgejoは同じhostnameでWebとSSHを提供する。公開時、所有OSはForgejo内蔵SSH server（user `git`）を `backendUrl` のaddressの2222でlistenさせ、TraefikがTCP 22からそこへ中継する（`private` はHTTPと共通）。`forgejo.sshAddresses`（既定[]=全address）を指定するとTraefikはそのgateway addressごとに22でlistenしてfirewallもそのaddress宛てだけを許可し、local DNSもそのhostnameへ `ingressAddresses` のうち一致するaddressだけを返す。同じ22を使うhost sshdは別addressへbindする。`forgejo.trustedProxies`（IP/CIDRのlist、既定loopbackのみ）は`X-Forwarded-*`を信頼するproxyで、公開時は`backendUrl`へ接続してくるgateway（Traefik）のaddressを利用側が列挙する。未指定のままではclient IPがgateway addressとして記録される。

Traefikの`readTimeout`（既定null＝Traefikの既定60秒）はHTTPS entrypointがrequest全体（bodyを含む）を読む上限で、binary cacheへの大きなpushや大きなuploadが60秒を超えて499/504になる場合に延ばす（遅いclientにも長く待つため、必要な分だけにする）。`accessLog.enable`（既定false）は`/var/log/traefik/access.log`へ最小JSONログを記録する（header・queryは保存しない、日次rotation、`accessLog.rotate`は既定7世代＋現行）。`fail2ban.enable`（既定false、access log必須）は公開registryのForgejo・Immich・Jellyfin・AttOsHoYoDashboard・AttOTubeの検証済みログイン失敗だけをhostname・method・path・statusで絞り、gatewayの`traefik-auth` jailで全port・protocolを遮断する。既定は10分10回・1時間（反復時延長、最大1日）で、調整は標準`services.fail2ban.jails.traefik-auth.settings`、信頼IPはconsumerの`services.fail2ban.ignoreIP`を使う。Vaultwardenの400は正常な2FA要求とも重なるため数えない。その他の未対応サービス・メール/Forgejo SSHのTCP認証失敗は検出しない。根拠・制約は[Wiki](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-traefik)を参照。

Traefikは全HTTPS routerにHSTS（1年、subdomainを含まない）と`nosniff`のheader middlewareを付け、TLS 1.2未満を拒否する（frame/CSP等のpolicyは各applicationが持つ）。`traefik.listenServices`（既定[]）はlistenerがbindするaddressを作るnetwork setup service（dummy interface等）で、Traefikのwants/afterへ追加する。

SearXNGの公開 `searxng.limiter`（既定true）はrate limiter・bot対策をlocal Valkey socket付きで有効にする。falseはscrapingに晒すため、loopbackからしか届かない単独利用でだけ検討する。`trustedProxies`（文字列list、既定[]）はclient addressを判別するために `X-Forwarded-For` / `X-Real-IP` を信頼するreverse proxyのaddress/CIDRで、loopbackは引き続き信頼する。`passNetworks`（文字列list、既定[]）はlimiter・bot対策を除外して無制限のAPI利用を許すclient address/CIDRで、信頼する自動化hostなど最小範囲に絞る。どちらも `limiter = true` が必要。`environmentFile`の`SEARXNG_SECRET`は必須で、未設定ならsettings生成前にunitが失敗する。
Atticの公開入力は `attic.{dataDir,environmentFile,retentionPeriod}`。`dataDir`（local配置時必須）に `server.db`（SQLite）と `storage/`（NARのchunk）を置き、upstreamのDynamicUserではなく静的account `atticd` で書く。`environmentFile`（local配置時必須）はJWT署名鍵 `ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64` を持つdotenvのruntime path。`retentionPeriod`（既定 `"30 days"`）は作成・最後のアクセスがともにそれより古いobjectをGC（12時間ごと）で消す既定の保持期間で、cacheごとに `attic cache configure` で変えられる。chunkingはupstreamの既定値（64KiB以上のNARを平均64KiBに分割）、圧縮はzstd。`api-endpoint` は `https://<FQDN>/`、`allowed-hosts` はそのhostnameだけ。cacheの作成・tokenの発行は適用後に `atticd-atticadm make-token` と `attic`（attic-clientを同梱）で行う。
OpenCloudの公開共有linkは既定でpasswordを必須にする（`OC_SHARING_PUBLIC_SHARE_MUST_HAVE_PASSWORD=true`）。Jellyfinの保存先は`jellyfin:jellyfin` 0750で作る。Jellyfinの`mediaDir`（任意）はytdl-subの出力を`/ytdl-sub`へread-onlyで見せ、公開配置ではytdl-subも有効にする。`mediaDirs`（pathのlist）は同じpathのままread-onlyで見せ（ライブラリが実pathを使える）、`RequiresMountsFor`にも入れる。
attos-hoyo-dashboardの `timezoneOffset`（`+09:00`形式、local配置時必須）はdailyリセット時刻の固定UTC offsetで、`time.timeZone`から導出しない。DBはimageが作る`POSTGRES_USER`（superuser）で接続する。任意の `metricsEnvironmentFile` は `METRICS_TOKEN=…` を含むdotenvのruntime pathで、app containerだけに渡す。設定したときだけ `/metrics` がBearer token付きで公開される。

OpenSSH serverの公開 `modules.openssh.passwordAuthentication` は既定false。trueならpassword/PAM keyboard-interactiveを許可し、falseと矛盾するnative認証上書きは拒否する。listener・firewall・AllowUsers・root login policyはconsumerが標準NixOS optionで設定する。
Vaultwardenの公開 `signupsAllowed` は既定false。false時はそれを上書きするdomain whitelistも空にする。whitelistはSSOと共有され、SSOの実効domain制限への影響は別途確認する。設定はNixと `environmentFile` だけが正で、`CONFIG_FILE` を読み書きできないpathに向けるため既存 `dataDir/vw-data/config.json` は読まれず、adminパネルの設定保存は永続化しない。

MCSManagerはnative web/daemonを別の非root accountで動かし、Docker socketを渡さない。`dataDir`、既存 `webUser` / `daemonUser` / `group`、runtime `daemonKeyFile` をconsumerが供給する。`generateDaemonKey=true`（既定false）は `dataDir/daemon-key` をroot 0600で初回のみatomic生成し、既存keyを置換しない。この場合 `daemonKeyFile` はnullまたは同pathに限る。管理 `backendUrl` / `daemonBackendUrl` は同じprivate HTTPS hostnameのwebと `/daemon/`（prefixをstripしない）へproxyする。`listenAddress` は既定loopback、management portは自動で開けない。`backendAddress` / `tcpPorts` / `udpPorts` は独立したゲーム公開で、privateはゲームを非公開にしない。初期管理者はprivate初期化UI、または任意のruntime `initialAdminFile`（userName/bcrypt passWord hash）で作成し、既存usersは保持する。daemonのPATHの `java` は `pkgs.jre_headless`。`javaPackages`（既定 `{ }`）の各entryは `java<name>` コマンド（例: `{ "25" = pkgs.jdk25_headless; }` で `java25`）として追加され、別のJava versionが必要なinstanceは起動コマンドでそれを指定する。

Hermesはupstreamのrelease（`flake.nix`の`hermes-agent` tag、`flake.lock`を参照）のNixOS module（`services.hermes-agent`、native systemd）で、gateway（cronを実行）の`hermes-agent`とdashboard（ブラウザChat/TUI）の`hermes-backend`を動かす。公開入力は `hermes.{dataDir,user,group,backendUrl,apiServerBackendUrl,readOnlyPaths,sandbox}`（`dataDir`はlocal配置時必須、`user`/`group`は既定`hermes`の既存account、`backendUrl`は有効なrecordで必須）、公開recordは `private = true` 必須。`apiServerBackendUrl`（既定null）を指定すると、同じhostnameの`/api-server/`をprefixを外してgatewayのAPI server（OpenAI互換、既定8642）へ中継し、dashboardと同じprivate allowlistを付ける。API serverの有効化・bindはruntimeの設定で、このoptionは行わない。`dataDir`がHOMEで、`HERMES_HOME`は`<dataDir>/.hermes`、作業directoryは`<dataDir>/workspace`。dashboardのbindは既定で単独時`127.0.0.1`、公開時`0.0.0.0`。`services.hermes-agent.backend.host`で変更する。`sandbox = true`（既定）では`users.users.<user>.linger`は禁止（user managerのcron workerがsandbox外で動くため。無効時cronはgateway内で動く）。gatewayのunitは`hermes gateway run --replace`で起動する。Hermesのclient（Kanban worker・cron・chat）はgatewayが止まっている間に、upstreamのunit名`hermes-gateway.service`だけを探し、見つからなければunit外にidle終了付きのgatewayを自動起動する。このunitは`hermes-agent.service`なので、再起動の間にclientが動いているとunit外のgatewayができる。`--replace`でunitがそれを引き継ぎ、unitが「すでに動いている」として終了し続けることを防ぐ。`services.hermes-agent.extraArgs`の利用側の値はこの後ろに付く。
両unitは`hermes.sandbox = true`（既定）で既定拒否のsandboxで動く。`/mnt` `/media` `/srv` `/opt` `/var` `/run`をtmpfsで空にし、`ProtectHome = "tmpfs"`で`/home` `/root`を隠し、`dataDir`をread-write、明示した`hermes.readOnlyPaths`（絶対pathのlist、既定[]）をread-onlyでbindする（`bash -l`用の`/run/current-system`、glibcが`/var/run/nscd`で探すnscd、systemd-resolvedの`/run/systemd/resolve`はread-only）。`ProtectSystem=strict`、`NoNewPrivileges`、capabilityなし、`PrivateDevices`、`ProtectProc=invisible`。Hermesはsudo・`trusted-users`を持たず、`nix shell nixpkgs#...`と、`extraPackages`の`nix`・`devenv`で作業ごとの環境を宣言的に組む（upstreamの実行時tool `nodejs`・`ripgrep`・`ffmpeg-headless`も入れる。terminalの`bash -l`がpackage wrapperのPATHを外すため）。宛先の制限（private network・localhost）はhost固有値なので利用側のfirewallで行う。
upstreamはactivation時に`config.yaml`へNixの`settings`（既定は`terminal.cwd`のみ）をdeep mergeし、`.managed`を置く。他のkey、`.env`、認証・履歴は変更しない。両unitは`HERMES_MANAGED=false`とHermesのmanaged scope（`HERMES_MANAGED_DIR`）で、Nixが書くkeyだけを固定し、他のkeyはHermesが`hermes config set`で変更できる。sandbox有効時のunit外のshellは`.managed`により全keyが変更不可のまま。`sandbox = false`はOS全体がHermes専用の信頼境界（専用container等）の場合だけ選ぶ。両unitから全filesystemが見えるため`readOnlyPaths`は空必須で、linger禁止も適用しない。upstreamの`NoNewPrivileges`・`ProtectSystem`・`PrivateTmp`も無効にし、gatewayの子として動くagentのtoolが利用側で許可されたsudo・system全体への書込みを使えるようにする。`/tmp`はSSH sessionと共有する。CLIとpython3をsystem-wideに導入し、全PAM sessionへ`HERMES_HOME`・`HERMES_MANAGED=false`・unitと同じ`HERMES_MANAGED_DIR`をexportする。login shellとHermes DesktopのSSH接続（remoteで`hermes serve`を起動）がgatewayと同じstate・managed scopeを使う。provider/model、内蔵password認証、`dashboard.public_url` / `trusted_proxies` はoperatorがruntimeでbootstrapし、その後dashboardから編集する。内蔵password認証はVPN/trusted network専用。proxyの実IPをtrustする。詳細は[公式dashboard](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/web-dashboard.md)。

`hermes.botDesktop`のpackage・fontは`modules.bot-screen-host`を有効にして入れる。
`hermes.botDesktop`（既定false）はBot Screen（TigerVNC Xvnc + Xfce core）・DejaVuとNoto CJK font・computer_use用の`attopkgs.cua-driver`をgateway・dashboard backend・SSH/Desktop sessionへ供給する。`sandbox = false`が必須で、X11 socketをsession間で共有する。driverはNixの絶対pathを`HERMES_CUA_DRIVER_CMD`で指定し、PMによる個別install・repairを避ける。toolsetの有効化と`bot_desktop.*`は`hermes config set`でNixの外で管理する。

### 監視・操作のcatalog（`modules.service-catalog`）

各サービス種類のmoduleは`modules/<kind>/catalog.nix`で、registryの1件（`{ hostname, cfg }`）から表示名・アイコンの種類・systemd unit・許可する操作（`start`／`stop`／`restart`）・到達確認のpath・開始時の選択肢（Strataの`models`ごとのunit）を返す関数を`modules.service-catalog.kinds.<kind>`に1回だけ宣言する。`ps.catalog config`は有効で`deploy = true`の項目を宣言のある種類だけhostnameごとに1サービスへまとめる（同じhostnameの複数の種類はunit・操作を合わせ、題名は`order`の小さい方）。registryに無い基盤のunitは`modules.service-catalog.extraTargets`。attos-deck-agentを有効にしたhostでは、そのhostが所有するサービスのunitに`status`と許可した操作が`modules.attos-deck.agent.settings.units`へ自動で入る（`service-catalog.agentAllow`、既定true）。registryに1件足せば両方に出て、消せば消える（`checks.service-catalog`）。

HyperMonitorの公開入力は `hypermonitor.{hosts,agents,placement,prometheusUrl,forgejo,github,ahd,hermes,trustedProxies,sessionIdleHours,sessionMaxDays,ingestListen,ingestPeers,ingestInterface,briefRetentionDays,stateDirectory,package}`。`hosts`は表示するhost（`agent`・`optional`・`gpu`・`wol`・`suspendUnit`・`poweroffUnit`（そのhostの`modules.hypermonitor-power`のunit名）・`jobs`（attos-jobsの状態のURL。suspend・poweroffには必須で、作業かlocal loginがある・読めない間はserverが断る）・`flake`（`owner/repo`、mainとの差）・`report`（host-reportのURL））、`agents`はattos-deck-agentの経路（同じhostは`socket`、他は`ssh = "<user>@<address>"`）、`placement.<owner>`はregistryの`host`がdashboardのhostでない所有者（guest）をどのhostに出しどのagentで操作するか。各`tokenFile`はruntime pathで`LoadCredential`で渡す。生成したTOMLはbuild時に`hypermonitor check-config`で検証し、`/etc/hypermonitor/config.toml`にも置く（`sudo hypermonitor passwd --config /etc/hypermonitor/config.toml`でpasswordを設定）。unitは専用user `hypermonitor`・`StateDirectory`・同じhostのagent socket group。`ingestListen`はbridge専用のlistenerで、serverは`ingestPeers`のaddressにだけ答える。`ingestInterface`を書くと、そのinterfaceから来る`ingestPeers`にだけnftablesのinputでportを開ける。bridge側は`modules.hypermonitor-bridge = { enable; server; hermesHome; user; categories; settleSeconds; hermesPackage; promptListen; chatUrl; historyDays; }`（unit `hypermonitor-bridge.service`、`ProtectSystem=strict`、設定はbuild時に`hypermonitor check-config --bridge`で検証）。`hermesPackage`が無い間はHermesのhomeは読み取りだけで、dashboardからの命令は受けない。`hermesPackage`を書くと、bridgeがその`bin/hermes`で回答（`kanban comment`＋`unblock`）とカードの再開（`unblock`）を固定の引数で実行するので、unitはHermesのhomeを書けるようになり、`MemoryDenyWriteExecute`を外す（bridge自身は`kanban.db`を読み取りでしか開かない）。`promptListen`（IPv4のloopback）と`chatUrl`（`{session}`をsession idに置き換える）を書くと、Hermesの`hooks.outbound`（`on_session_prompt`・`on_session_prompt_settled`、url `http://<promptListen>/prompt`）からchatの質問を受け、chatへのlink付きのイベントにする。電源を操作されるhost側は`modules.hypermonitor-power = { enable; publishJobs; }`：rootの`hypermonitor-suspend.service`・`hypermonitor-poweroff.service`（`Type=exec`、2秒待ってlogind経由の`systemctl suspend`／`poweroff`。shutdown-hold等のdelay inhibitorが効く）を作り、attos-deck-agentの許可リストにこの2つの`start`・`status`だけを足す。`publishJobs`（既定true、attos-jobsとhost-reportのpublishが必要）は`/run/attos-jobs/status.json`をhost-reportの公開directoryに`attos-jobs.json`としてlinkする。SSHの鍵は初回起動時に`<state>/ssh/id_ed25519`へ作り、公開鍵を毎回journalへ出すので、他hostの`attos-deck` accountへ`restrict,command="…attos-deck-agent ssh"`付きで登録する。
AttOTubeの公開入力は `attotube.{saveRoot,libraryFolders,user,group,stateDirectory,trustedProxies,sessionIdleHours,sessionMaxDays,jellyfinUrl,jellyfinWebUrl,jellyfinApiKeyFile,jellyfinPathMap,ytdlpPackage,selfUpdate,ytdlpExtraArgs,controlSocketGroup,migrateFrom,migrateCookieFile,migrateSubscriptions,package}`。`saveRoot`（local配置時必須）と`libraryFolders`（既定`YouTube`・`Twitch`・`niconico`）はtmpfilesで`user`:`group`の0755で作り、unitが書けるのは`saveRoot`とstate directory（0700、`UMask=0022`）だけ。`user`・`group`は既定`attotube`のときだけ作り、既存のaccountを渡すとそのaccountで動く。生成したTOMLはbuild時に`attotube check-config`で検証し、`/etc/attotube/config.toml`にも置く（`sudo attotube passwd --config /etc/attotube/config.toml`でpasswordを設定）。`[tools]`は`ytdlpPackage`（null＝利用ホストの`pkgs.yt-dlp`）、その`dependencies`と`optional-dependencies.default`（yt-dlp-ejs）入りのPython（更新版のzipappを動かす）、`ffmpeg-headless.bin`、deno。`selfUpdate`（既定true）はGitHubから公式releaseを取ってstate directoryへ置く。`jellyfinApiKeyFile`はruntime pathで`LoadCredential`で渡す。unitは`ytdl-sub`と同じsandbox（`PrivateUsers`・`ProtectSystem=strict`・`ProcSubset=pid`など。denoのJITのため`MemoryDenyWriteExecute`は付けない）。`controlSocketGroup`を書くと`/run/attotube/control.sock`（0660。dirはtmpfilesで作る`user`:そのgroupのsetgid 2750で、RuntimeDirectoryにはしない：systemdがExec*のたびにその持ち主とmodeを戻すため）を開き、そのgroupのuserが`attotube ctl --config /etc/attotube/config.toml`を使える。`migrateFrom`を書くと手動でだけ始めるoneshotの`attotube-migrate-dry-run.service`と`attotube-migrate.service`（`--apply`）を作る。`rename`はmount pointをまたげないので、両unitは`saveRoot`と`migrateFrom`の共通の親directoryを書ける（同じfile systemで、共通の親が`/`でないこと）。`migrateCookieFile`は`LoadCredential`、`migrateSubscriptions`（フォルダ名 → URL）は`--subscription`になる。

host-reportのJSONは`system.configuration_revision`（`nixos-version --json`の`configurationRevision`、利用側が`system.configurationRevision`を設定したときだけ）も持つ。

### 複数マシンへの配置

各サービスの `host` に実際の `networking.hostName` を指定する。有効時は必須。
複数OSで同じnamespaceを共有でき、`enable && deploy && host一致` の実体だけが起動する。
`deploy` は全サービスで既定true。通常は `enable` と `host` だけで選択し、
`deploy = false` は管理外endpointの登録に使う。
DNS・CNAME・gatewayは配備先によらず有効な全endpointを参照する。
`host` はSSH aliasや親ホスト名ではなく、サービスが動くOS自身のhostname。

保存先・runtime secret等のlocal必須値は所有OSだけで要求する。
backendの到達性、firewall、ユーザー・secretsの供給はconsumerが管理する。
Traefikはgateway host上のnative serviceで、各 `backendUrl` へ直接接続する。Open WebUIはTerminalと同じhostのlocal Docker bridge `backend-open-terminal` で接続し、SearXNGへは有効なSearXNG recordの `<backendUrl>/search` で接続する（containerから届くaddressを選ぶ）。WebUIの `backend-ollama` bridgeはinterface名 `br-open-webui` 固定で、host Ollamaへの許可はconsumerのfirewallで行う。
同一host上のlocal deploymentはサービス種別ごとに1件まで。Groupwareの暗黙Mailserver依存も同じhostを継承する。

code-serverも `enable = true; host = "<所有OS>";` でnative実体を有効にする。
単独利用は同じtyped入力を`modules.code-server`へ指定する。
code-serverは既定password認証でruntime `environmentFile` が必須（`PASSWORD` または
`HASHED_PASSWORD`）。単独利用は127.0.0.1:4444、公開時は他のnative serviceと同じく `backendUrl` のaddress:portでlistenする（全interfaceへbindしない）。更新・telemetryは既定無効で、保存済みの設定・認証は上書きしない。
Nerd Font組み込みpackage（`attopkgs.code-server { src = <固定したstandalone release>; }`）は、
公開 `code-server.packageSource` にstandalone releaseを渡して選ぶ。実行account・auth等は標準 `services.code-server.*` で変え、account作成・権限はconsumerが保持する。

OllamaとOpen WebUIは`modules/ollama/`で一つのmoduleとして扱う。公開`modules.public-services.<FQDN>.ollama.enable`は所有OSのbackendを有効化し、同じrecordの`webui=true`で任意のWebUIも有効化する（既定false）。WebUI無効時はUI用Docker/Terminal・secret/path・HTTP proxy routeを作らない。WebUIは独立したrecordを持たず、container/unit名は`open-webui`を使う。`modules.ollama`は以下の単独利用入口としても使用できる。既存Paseoはpublic-to-global bridgeを保持する。

### localhost単独利用

`modules.<service>.enable = true`で公開registryなしに同じ実装を起動できる。サービス固有の既存typed入力を再利用し、公開endpoint用の`host/deploy/private/backendUrl/backendAddress`は不要。`hostname`は既定`localhost`で、DNS/CNAME/Traefikへの登録はしない。公開local配置との同時有効化は拒否するが、別owner/管理外endpoint登録との併用は可能。

```nix
modules.ollama.enable = true;
modules.vaultwarden = {
  enable = true;
  dataDir = "/srv/vaultwarden";
  environmentFile = "/run/secrets/vaultwarden.env";
};
```

native serviceは127.0.0.1でlistenし、OCI frontendはloopbackだけへportをpublishして通常Docker bridgeを使う（Open WebUIだけはhost networkで127.0.0.1へbind）。data/credential等の既存必須入力はcallerが供給する。対応port・native mail TLS・WebUIの任意連携・SSH scopeは[public-services Wiki](https://git.attodao.cc/AttODao/attos-nix-modules/wiki/module-public-services)を参照。Paseoは既存`modules.paseo`（hostname既定localhost）、SSH serverは`modules.ssh.server.enable`（`modules.ssh.enable`はclient）。
保存先・秘密・公開hostname・subscriptions・Incus instance定義はconsumerが所有する。
サーバーの追加入力は`dns.listenAddresses`、公開`ollama.{package,home,modelsDir,listenAddress,port,loadModels,environmentVariables,webui}`（`host`は所有OS、`listenAddress`はbind）、`incus.{package,preseed,initrdKernelModules,preseedKernelModules,rebuild.flake}`。
Headscale（Tailscaleの制御サーバー）は`backendUrl`でlistenし、`server_url`は`https://<FQDN>`、中継はTailscale社の公開DERP、addressは100.64.0.0/10・fd7a:115c:a1e0::/48から登録順に割り当てる。`baseDomain`（有効時必須、FQDNを含まない）はMagicDNSのnode名の親domain。`nameservers`（既定`[]`）を指定すると、公開registryの他の全hostnameをsplit DNSでそのresolverへ問い合わせさせる（`override_local_dns = false`。それ以外の名前は端末自身のDNS）。`ingressAddress`（既定null）を指定すると、同じhostnameをMagicDNSのextra record（SSH endpointは`ssh.address`）としてclient自身が解決する（dnsmasqの`localise-queries`は受信interfaceでaddressを選ぶため、tailnetから転送された問い合わせには全addressを返してしまう）。resolver・ingressのaddressをtailnetへ届ける（subnet route等）のはconsumer。clientは制御サーバーへtunnelの外から接続するため、Headscale自身のhostnameはsplit DNSから外し、local DNSは`dns.headscaleAddress`（登録時必須）の1つだけを返す。`policy`（既定null＝policyなしで全通信許可・routeは手動承認）はHeadscaleのpolicy（ACL・`autoApprovers`）をJSONで渡す。metricsは127.0.0.1:9098。userの作成・端末の登録（事前認証キー）とTailscale client（標準`services.tailscale`）・firewall・port転送はconsumerが行う。
MailserverのsystemName/ACME、GroupwareのproductName、Vaultwardenの`extraHosts`（hostの`networking.hosts`へ追加）、Karakeepの非秘密environmentも公開service recordへ指定する。
Incusの公開 `guests.<name>.{type,launchConfig,managedDeviceNames}`（`type` は `virtual-machine` / `container`）はhost activationでは適用せず、`guest <name> boot|stop|delete|rebuild [action]` で明示的に操作する。`boot` は不足guestだけ `rebuild.flake`（registry別名やgit URLなどのflake参照。毎回最新を取得し、`rebuild ACTION FLAKE` か `--flake` で上書き可能）の標準NixOS metadataとVMならqcow2、containerならsquashfsをbuild・importして作成し、作成用imageを削除する。同名の別type instanceは削除/変換せず拒否する。consumer guestは標準 `incus-virtual-machine-image.nix` / `incus-container-image.nix` とroot password lockを明示する。初期login password/private fileの再供給は `guest <name> passwd <user>` / `guest <name> push-file <user> <source> <home-relative-path>`。bootstrapは既存認証を上書きせず、file配送はuser権限で行う。storage wipeはactivationとは別工程。
Forgejo runnerは有効化したhostで動き、jobはDocker containerで実行する。Forgejoのuser/org runnerとしての登録scopeが信頼境界になるため、hostを信頼して任せられるownerだけに登録する。nixpkgs標準 `services.forgejo-runner` を使い、Forgejoの「新しいランナーを作成」で得た `uuid` と、対になるtokenだけを含む `tokenFile` が必要（廃止された登録トークンには非対応）。`docker=false` はhost実行専用runner用。`url`（既定null）は接続先Forgejo URLで、nullならstandalone instanceまたはpublic-servicesに登録した単一hostnameから導出する。`fetchInterval`（既定null）は `runner.fetch_interval` で、nullはrunner既定の2秒を使う。同じlabelの別runnerより長くすると、そのrunnerが停止中・busyのときにjobを拾いやすくなる。`jobLimits.cpus` と `jobLimits.memory`（ともに既定null）はjob containerのDocker `--cpus` と `--memory` で、nullは無制限。memory指定時は同値の `--memory-swap` も設定しswapを使わせない。`dockerHost`（既定null）は `container.docker_host` で、nullは `-`（socketを渡さない）。`"automount"` はhostのDocker socketを全jobへmountし、workflowにrunner hostのrootを与えるため明示opt-inに限る。Incus guestへのfile配送は `incus.guests.<name>.credentialFiles`（既定{}）のguest絶対destination→host runtime sourceを使う。値はsource pathの文字列
Paseo 0.12.0を固定し、runtime latest取得をしない。Forgejo（LTSでなく`forgejo`）・Immich・Vaultwarden・Jellyfin・SearXNG・ytdl-sub・Karakeepは利用ホストのnixpkgsのpackageを使う。OpenCloud（rolling）は利用ホストのnixpkgsのgeneric.nixで9.0.0を組む`attopkgs.opencloud`を使い、nixpkgsが9.0.0以上になったらそちらに切り替わる。既存dataを作ったversionより古いpackageへ戻さない（Open WebUIはnixpkgs版がimageより古いためDockerのまま）。
localサービスの必須値、Docker依存、既存stateの扱いは[Wiki](https://git.attodao.cc/AttODao/attos-nix-modules/wiki)の各moduleページを参照。

## ホスト側に残すもの

機器固有の音声設定、Steamのfirewall policy、Wallpaper Engine assets、unfree licenseの許可は利用側で管理する。
公開APIがある機能はそのoptionで選択し、package導入だけのアプリ、標準OBS設定、外部AAGLは利用側に残す。
`modules.openssh.enable` はserver有効化、`modules.ssh.enable` はclient設定で別の選択。
login-pinは`login-pin.user`に指定した1 accountのgreetd / TTYに限定する。
Open-Deckのupstream desktop entryは `--no-sandbox` を使うため、Electron sandboxは無効。

## 自動更新

更新PRは毎週土曜03:00 JSTに作る。flake input（`update/flake-inputs`）とcustom package（`update/packages`）のPRは、Hermesの定期job `nix-update-pr`（Forgejo Actionsではない）がmainをcloneし、`attos-ci` の同じ手順（`update-shared`／`update-packages`、`check-consumers --report-warnings`、`ATTOS_CI_COMMIT_ONLY` の `pr`）を `heavy run` でattodesk（届かなければhermes上のメモリ制限付きscope）で実行し、できたcommitをEruMaruとしてSSHのAGit push（`refs/for/main/update/<name>`、commitの件名がタイトル、本文がPR本文）で出す。同じtopicに古いPRが開いたままでfast-forwardにならない週は、日付付きtopic（`update/<name>-YYYYMMDD`）へ出す。変更が無ければ何もpushせず、手順が失敗した段階はpushしない（結果と失敗はHyperMonitorのnoticeになる）。続けて利用側（server-nix・personal-nix）の `update/flake-inputs` も同じjobが作る。binary cacheへのinput sourceのpushはしない（mainのpr-checkが埋める）。OCI imageのPRも同じ時刻にHermesの定期job `renovate-pr` が作る（下記）。どの更新もForgejo Actionsを使わず、APIのtokenも使わない。ホストのtoplevelはbuildせず評価だけで、`update/packages` だけが変更したcustom packageをbuildする（下記）。評価する利用側は `.forgejo/consumers`（1行に `owner/repo`）で、各repoの `nixosConfigurations` の全ホストを評価する（ホストの追加・廃止でこのファイルは変えない。`owner/repo:host,host` と書くとそのホストだけ）。PRのタイトル・本文は日本語。

- `update/flake-inputs`: HM revision・flake.lock。tagで固定したinput（`hermes-agent`・`scarlett-driver`）のtagはここでは上げない。
- `update/tag-<input>`: tagで固定したinput（`hermes-agent`・`scarlett-driver`）の新しいrelease tag。Hermesの `nix-update-pr.py` がinputごとに別のPRを出し、merge前にbuildとsmoke testで検証する（major更新も含む）。
- `update/packages`: version固定のcustom package（Open-DeckのAppImage、CC Pocket Bridgeを含む）、Pi plugin catalog（`modules/pi/resources.nix`）とskill repo（`modules/skills/sources.nix`）の固定。StrataのAPI専用image（`modules/strata/nixos.nix`）はRenovateの対象外で、registryのtag一覧から全flavorの`<version>-<flavor>`が揃う最新の数値版を選び、tag・digestをまとめて更新する。取得失敗や揃う版がない場合はimageの固定を変更しない。
- OCI image（`renovate/<name>`）: module内の `image = lib.mkDefault "name:tag@sha256:..."` とForgejo runner labelの `docker://name:tag@sha256:...` をimageごとのPRで更新する。規則は `renovate.json`（imageごとのPR、major更新は別PR、PostgreSQLのmajor更新はdump/restoreが必要なため無効、commit message・PR本文のheader/footer）。Hermesの定期job `renovate-pr` がmainをcloneしてRenovateを検出だけのmode（`RENOVATE_PLATFORM=local`、`RENOVATE_DRY_RUN=lookup`）で実行し、Renovateが決めたbranch名・タイトルのとおりtagとdigestを書き換えたcommitを、EruMaruとしてAGit push（`refs/for/main/renovate/<name>`）で出す。同じtopicのPRが開いていてすでに同じ固定なら何もせず、古い固定なら同じPRにcommitを足す。merge せずに閉じたPRと同じタイトルの更新は、Renovateと同じく再提案しない。

flake input・packageのPRは、このflakeのcheck・packagesの評価と利用側全ホストの `--override-input` 評価（buildなし）を通してから作る。`update/packages` はさらに、bumpでderivationが変わったpackageをx86_64-linuxでbuildする（評価ではbuild・installCheckが走らず、upstreamのlayout変更が実機の適用で初めて壊れるため）。buildに失敗したpackageはbumpを戻してPR本文に失敗logを載せ、PRを出した後でその回を失敗として通知する。評価で出た `evaluation warning:`・`trace: warning:` のうち `.forgejo/known-warnings`（1行1つの固定文字列。`^` で始まる行はmessageの先頭にだけ一致する。各行の上に出どころのcomment）に無いものはPR本文の「新しい評価warning」に載り、そのPRのpr-checkが失敗する。処理は `attos-ci`（[packages/README.md](packages/README.md)）。
checkが通った更新PRはHermesがmergeする。必要ならmerge前にホストで `nixos-rebuild build` する。利用側は各repoの週次更新PR（同じjobの続き）でpinを上げて採用し、各ホストが自身でbuild・適用する。
共有runnerは外部のjobも実行するため、このrepoと利用側repoのmainはbranch protectionでbotにPR作成だけを許す運用を推奨する。

## PRの評価

`.forgejo/workflows/pr-check.yml` はPR（AGitを含む）と手動実行で、PRのcommitに対して `attos-ci check-consumers` を流す（`checks.x86_64-linux` の各attributeを別々の `nix eval` processで評価し（まとめた `nix flake check` は評価だけのcheckが増えるとrunnerの6GiBに収まらないため）、`packages` 出力のdrvPathと、`.forgejo/consumers` の各repoの全ホストの `toplevel.drvPath` を評価する。`.forgejo/known-warnings` に無い評価warningがあれば、全ホストの評価後に一覧を出して失敗する。buildはしない）。続けて `attos-ci cache-push` で、取得したflake inputのsourceをattoboxのbinary cache（Attic、server-nix）へpushし、`attos-ci docs` でwikiのoption表を生成できることだけを確かめる（wikiはPRに含まれないため書き込まない）。server-nix・personal-nixにも同名のworkflowがあり、lockが固定する `attos-ci check-hosts` で各repoの全ホストを評価してから `nix flake check --no-build` を流し、各repoの `.forgejo/known-warnings` に無い評価warningで失敗する。

workflowの `NIX_CONFIG` は `https://cache.attodao.cc/ci`（private、tailnetとrunnerのjob containerから届く）をsubstituterに足す。flake.lockで固定したinputはnarHashからstore pathが決まるため、cacheにあればGitHubから取得しない（GitHubのrate limit（HTTP 429）でjobが失敗するのを避ける）。cacheに届かなければ `connect-timeout` の後で通常どおり取得する。pushにはsecret `ATTIC_TOKEN`（`atticd-atticadm make-token --sub ci --pull ci --push ci` で作るtoken）が要り、無いときはpushしない。利用側のmainのrunは、小さいhostでbuildできないclosure（server-nixのhermes guestのtoplevel）を `attos-ci cache-closure` でbuildして同じcacheへpushできる（メモリの大きいrunnerでだけbuildする）。

## option表の生成（wiki）

wikiの各 `module-<name>.md` のoption表（`<!-- attos-options:begin -->`〜`<!-- attos-options:end -->` の間）は生成物で、手では直さない。`.forgejo/workflows/docs.yml` がmainへのpush（と手動実行）ごとに `attos-ci docs <wiki>` を流し、ページが変わったときだけbot名義（attos-bot <bot@attodao.cc>）でwikiへcommit・pushする。生成は `nixosModules.default` を最小の `nixosSystem` で評価し、`options.modules` の宣言（`modules.public-services.<name>.<service>` の登録optionを含む）を宣言した `modules/<dir>` のページへ、option名・型・既定値・descriptionの表として書く（buildはしない）。表を直すときはmoduleのdescription・型・既定値（`defaultText`）を直す。markerの無いページは、手書きのoption表が1つだけならそれを置き換え、無いか複数あれば `## 実装` の前に `## option一覧` として足す。secretは `WIKI_TOKEN`（このrepoのwikiへ書けるtoken。pushのstepにだけ渡し、URLには入れない）。wikiは公開なのでcloneにtokenは使わず、`WIKI_TOKEN` が無いときは表を生成するだけでpushせず、warningを出して成功にする。

## 作業環境（nix-setup）

`workbench/` は、このrepo・server-nix・personal-nixを並べて扱う作業dir（nix-setup）のdevenvを持つ。`bash workbench/setup.sh <dir>` が `workbench/repos` のrepoをcloneし、`workbench` をimportする `devenv.yaml`・空の `devenv.nix`・`AGENTS.md`（`workbench/AGENTS.md` へのsymlink）を作る。worktree（`wt-add` / `wt-remove` / `wt-prune`）・状態表示（`repos-status`）・同期（`sync-repos`）・評価（`check-*` / `on-eval-host`、attodeskが届けばそこで評価）のscriptを持つ。使い方は `workbench/AGENTS.md`。

## 検証

`tests/default.nix` が評価だけのmodule testをflake check（`checks.x86_64-linux.*`）として持つ。buildはしない。

- `modules-disabled`: 最小のNixOS system（`tests/default.nix` のfixture）に `nixosModules.default` を足して何も有効にしないとき、足さないsystemとpackage名・systemd unit・`/etc`・users/groups・firewall・有効なservices/programsが変わらない。意図した差分はtest内の `allowed` に書く。
- `module-<name>`: そのfeatureだけを有効にした最小system（HMユーザー1人）のtoplevelが評価できる。公開serviceはregistry（`modules.public-services."<name>.attos-test.example"`、`host` はtestのhostName）で有効にする。有効時に必須のoptionはtest用の値を `tests/fixtures.nix` に置く。
- `home-manager-<name>`: `homeManager.<name>` だけのstandalone HM構成が評価できる。`home-manager-unknown-option` はtypoが拒否されることを確かめる。
- 一覧は `modules/` のdirから作るため、新しいmoduleは自動でtestされる。外すdirは理由付きで `skip`（`home-manager`・`public-services`）と `hmSkip`（`hyprland`・`attos-mouse`）に書く。

```sh
nix flake check --no-build 'path:.'
nix eval --raw 'path:.#checks.x86_64-linux.module-<name>.drvPath' # 1つのcheckだけ
nix eval --raw 'path:.#packages.x86_64-linux.<name>.drvPath' # 変更したpackage
```

全checkを1 processで評価するとメモリが解放されず、`nix flake check --no-build` のpeak RSSは約33GBになる（attodesk計測、checkは103個）。1つずつ別processで評価すると1 checkあたり最大約1.1GB（中央値約0.7GB）で済むため、メモリの少ないhost・CI（共有runnerは6GiB）ではcheckを1つずつ評価する（`nix eval --raw 'path:.#checks.x86_64-linux.<name>.drvPath'`）。testのsystemはmanual（option文書の評価）を無効にしている。

利用側では `--override-input shared "path:$(realpath ../attos-nix-modules)"` を付けて全OS・HM・imageを評価する。
