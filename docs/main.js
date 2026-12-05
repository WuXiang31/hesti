// Photo Tidy website: the only script on the page.
// The video autoplays muted (browsers block sound until you interact); this button turns sound on and off.
document.addEventListener('DOMContentLoaded', () => {
  const video = document.getElementById('film-video');
  const button = document.getElementById('film-sound');
  if (!video || !button) return;

  const label = button.querySelector('.film__label');

  button.addEventListener('click', () => {
    const soundOn = video.muted;          // muted now → turning sound on
    video.muted = !soundOn;
    if (soundOn) {
      video.currentTime = 0;              // start from the top so the music lines up
      video.play();
    }
    button.setAttribute('aria-pressed', String(soundOn));
    label.textContent = soundOn ? 'Sound off' : 'Sound on';
  });

  // Respect "reduce motion": don't autoplay, show the poster and controls instead.
  if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
    video.removeAttribute('autoplay');
    video.pause();
    video.controls = true;
  }
});
