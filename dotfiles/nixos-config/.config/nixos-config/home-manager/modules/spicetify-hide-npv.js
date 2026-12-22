// Spotify reopens the Now Playing view if it was open last time. Close it once at
// startup with the panel's own hide button; the playbar cover art still opens it.
// The panel may render a bit after the playbar, so look for it for ~3s once the
// playbar is up, then stop, so opening it yourself later is left alone.
(function hideNowPlaying(tries = 10) {
  if (!document.querySelector('[data-testid="cover-art-button"]'))
    return setTimeout(hideNowPlaying, 300);
  const hide = document.querySelector(
    'aside.NowPlayingView button[aria-label="Hide Now Playing view"]'
  );
  if (hide) hide.click();
  else if (tries) setTimeout(hideNowPlaying, 300, tries - 1);
})();
