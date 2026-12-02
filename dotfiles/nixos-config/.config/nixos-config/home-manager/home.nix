{
  stateVersion,
  username,
  inputs,
  ...
}:
{
  imports = [
    ./modules
  ];

  home = {
    username = username;
    homeDirectory = "/home/${username}";
    stateVersion = stateVersion;
  };

  nixpkgs.overlays = [
    inputs.nix-matlab.overlay
    # nix-matlab's library list, minus gtk2 and the deprecated xorg names (see matlab-libs.nix).
    (final: prev: {
      matlab = prev.matlab.override {
        targetPkgs = import ./modules/matlab-libs.nix inputs;
      };
    })
    # pykcs11's SWIG typemap still calls the Python 2 PyInt_FromLong, whose compat
    # define SWIG 4.5 dropped; this breaks gnome-secrets.
    (_: prev: {
      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (_: pyPrev: {
          pykcs11 = pyPrev.pykcs11.overridePythonAttrs {
            postPatch = "substituteInPlace src/pykcs11.i --replace-fail PyInt_FromLong PyLong_FromLong";
          };
        })
      ];
    })
  ];
}
