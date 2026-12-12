{ config, pkgs, ... }:

let
  # How loud the laptop mic is at 100%, as a percent of the hardware maximum
  # (Capture +30 dB plus Internal Mic Boost +30 dB, which distorts).
  # Lower it if the mic still sounds blown out, raise it if it's too quiet.
  micMaxVolume = 40;

  # PipeWire's mixer paths, with the internal mic capped by volume-limit, so
  # the slider's 100% is the cap and the rest of the range scales below it.
  acpPaths = pkgs.runCommand "acp-paths-mic-limit" { } ''
    src=${config.services.pipewire.package}/share/alsa-card-profile/mixer/paths
    mkdir $out
    ln -s $src/* $out
    rm $out/analog-input-internal-mic.conf
    # The volume curve is cubic, so p% is 60*log10(p/100) dB. Take that off
    # the boost first (10 dB steps, max 3), then Capture (0.75 dB steps, max 63).
    read boost cap < <(awk -v p=${toString micMaxVolume} 'BEGIN {
      r = -60 * log(p / 100) / log(10); b = int(r / 10); if (b > 3) b = 3
      r -= 10 * b; print 3 - b, 63 - int(r / 0.75 + 0.999) }')
    sed -e "/^\[Element Capture\]/a volume-limit = $cap" \
        -e "/^\[Element Internal Mic Boost\]/a volume-limit = $boost" \
        $src/analog-input-internal-mic.conf > $out/analog-input-internal-mic.conf
  '';
in
{
  # Enable sound.
  # services.pulseaudio.enable = true;
  # OR
  # rtkit (optional, recommended) allows Pipewire to use the realtime scheduler for increased performance.
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true; # if not already enabled
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    wireplumber.enable = true;
    # If you want to use JACK applications, uncomment the following
    #jack.enable = true;

    # The Meet-Mix / Meet-Mic loopbacks live in Home Manager (meet-mic.nix).
  };

  # WirePlumber runs the ALSA monitor, so it is the one that reads the paths
  systemd.user.services.wireplumber.environment.ACP_PATHS_DIR = "${acpPaths}";
}
