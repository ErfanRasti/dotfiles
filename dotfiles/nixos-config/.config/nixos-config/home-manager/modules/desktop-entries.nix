{ pkgs, lib, ... }:
let
  # Web apps run as `chromium --app` windows, keyed by their icon name. `match` is the
  # content script's URL pattern: WhatsApp's is only the main page, so the call popout keeps
  # the title the window rules look for.
  webApps = {
    whatsapp = {
      name = "WhatsApp";
      host = "web.whatsapp.com";
      match = "/";
    };
    instagram = {
      name = "Instagram";
      host = "www.instagram.com";
      match = "/*";
    };
  };
  # Chromium titles an --app window with the page's <title>, or with the host when that
  # is empty. WhatsApp Web often leaves it empty, so the window read "web.whatsapp.com".
  # This extension puts the app name in an empty title and keeps unread counts like
  # "(3) WhatsApp". It watches only <head>, which changes far less than the page body.
  webAppTitles = pkgs.runCommand "web-app-titles" { } ''
    mkdir $out
    cat > $out/manifest.json <<'EOF'
    ${builtins.toJSON {
      manifest_version = 3;
      name = "Web app titles";
      version = "1";
      content_scripts = [
        {
          matches = lib.mapAttrsToList (_: a: "https://${a.host}${a.match}") webApps;
          js = [ "title.js" ];
          run_at = "document_end";
        }
      ];
    }}
    EOF
    cat > $out/title.js <<'EOF'
    const name = ${builtins.toJSON (lib.mapAttrs' (_: a: lib.nameValuePair a.host a.name) webApps)}[location.host];
    const fix = () => {
      const t = document.title.trim();
      const want = !t || t === location.host ? name : t.replace(name + " Web", name);
      if (want !== document.title) document.title = want;
    };
    new MutationObserver(fix).observe(document.head, { subtree: true, childList: true, characterData: true });
    fix();
    EOF
  '';
in
{
  # StartupWMClass is the --app window's app id, so noctalia can match the window to
  # the entry's icon.
  imports = [
    {
      xdg.desktopEntries = lib.mapAttrs (icon: a: {
        inherit (a) name;
        inherit icon;
        exec = "chromium --load-extension=${webAppTitles} --app=https://${a.host}";
        categories = [
          "Network"
          "Chat"
        ];
        settings.StartupWMClass = "chrome-${a.host}__-Default";
      }) webApps;
    }
  ];

  # GNOME Settings ships with OnlyShowIn=GNOME, so shells running under other
  # desktops (umbriel/noctalia) drop the entry and fall back to fuzzy token
  # matching, which resolves org.gnome.Settings to nvidia-settings' icon.
  # Derive the entry from the installed package, minus the OnlyShowIn filter.
  xdg.dataFile."applications/org.gnome.Settings.desktop".source =
    pkgs.runCommand "org.gnome.Settings.desktop" { } ''
      sed -e '/^OnlyShowIn=/d' \
        -e 's|^Exec=gnome-control-center|Exec=env XDG_CURRENT_DESKTOP=GNOME gnome-control-center|' \
        ${pkgs.gnome-control-center}/share/applications/org.gnome.Settings.desktop > $out
    '';

  xdg.desktopEntries.google-chrome = {
    name = "Google Chrome";
    genericName = "Web Browser";
    comment = "Access the Internet";
    exec = "google-chrome --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-features=TouchpadOverscrollHistoryNavigation %U";
    startupNotify = true;
    terminal = false;
    icon = "google-chrome";
    type = "Application";
    categories = [
      "Network"
      "WebBrowser"
    ];
    mimeType = [
      "application/pdf"
      "application/rdf+xml"
      "application/rss+xml"
      "application/xhtml+xml"
      "application/xhtml_xml"
      "application/xml"
      "image/gif"
      "image/jpeg"
      "image/png"
      "image/webp"
      "text/html"
      "text/xml"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
    ];

    actions = {
      "new-window" = {
        name = "New Window";
        exec = "google-chrome --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-features=TouchpadOverscrollHistoryNavigation";
      };

      "new-private-window" = {
        name = "New Incognito Window";
        exec = "google-chrome --incognito --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-features=TouchpadOverscrollHistoryNavigation";
      };
    };
  };

  xdg.desktopEntries.microsoft-edge = {
    name = "Microsoft Edge";
    genericName = "Web Browser";
    comment = "Access the Internet";
    exec = "microsoft-edge --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-features=TouchpadOverscrollHistoryNavigation %U";
    startupNotify = true;
    terminal = false;
    icon = "microsoft-edge";
    type = "Application";
    categories = [
      "Network"
      "WebBrowser"
    ];
    mimeType = [
      "application/pdf"
      "application/rdf+xml"
      "application/rss+xml"
      "application/xhtml+xml"
      "application/xhtml_xml"
      "application/xml"
      "image/gif"
      "image/jpeg"
      "image/png"
      "image/webp"
      "text/html"
      "text/xml"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
    ];

    actions = {
      "new-window" = {
        name = "New Window";
        exec = "microsoft-edge --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-features=TouchpadOverscrollHistoryNavigation";
      };

      "new-private-window" = {
        name = "New InPrivate Window";
        exec = "microsoft-edge --inprivate --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-features=TouchpadOverscrollHistoryNavigation";
      };
    };
  };
  xdg.desktopEntries.code = {
    name = "Visual Studio Code";
    comment = "Code Editing. Redefined.";
    genericName = "Text Editor";
    exec = "code --enable-features=UseOzonePlatform --ozone-platform=wayland %F";
    icon = "visual-studio-code";
    type = "Application";
    startupNotify = false;
    categories = [
      "TextEditor"
      "Development"
      "IDE"
    ];
    mimeType = [ "application/x-code-workspace" ];

    actions = {
      "new-empty-window" = {
        name = "New Empty Window";
        exec = "code --new-window --enable-features=UseOzonePlatform --ozone-platform=wayland %F";
        icon = "visual-studio-code";
      };
    };
  };
}
