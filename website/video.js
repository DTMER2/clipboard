const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
const japanese = document.documentElement.lang === 'ja';

document.querySelectorAll('.demo').forEach(figure => {
  const video = figure.querySelector('video');
  const errorMessage = figure.querySelector('.video-error');

  async function play() {
    errorMessage.hidden = true;
    try {
      await video.play();
    } catch (error) {
      if (error.name === 'AbortError') return;
      if (error.name !== 'NotAllowedError') {
        errorMessage.textContent = japanese ? '動画を再生できませんでした。ページを再読み込みしてください。' : 'The video could not play. Please reload the page.';
        errorMessage.hidden = false;
      }
    }
  }

  function applyMotionPreference() {
    video.autoplay = !reducedMotion.matches;
    if (reducedMotion.matches) video.pause();
    else play();
  }

  video.muted = true;
  reducedMotion.addEventListener('change', applyMotionPreference);
  applyMotionPreference();
});
