// The only script on the page: the Copy button. Nothing is sent anywhere.
(function () {
  var button = document.getElementById('copy');
  var source = document.getElementById('cmd');
  if (!button || !source) return;
  var label = button.getAttribute('data-label') || 'Copy command';
  var timer;

  function done(text) {
    button.textContent = text;
    clearTimeout(timer);
    timer = setTimeout(function () { button.textContent = label; }, 2200);
  }

  function selectText() {
    var range = document.createRange();
    range.selectNodeContents(source);
    var sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(range);
  }

  button.addEventListener('click', function () {
    var text = source.textContent.trim();
    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard.writeText(text).then(function () { done('Copied'); }, function () { selectText(); done('Press Ctrl+C'); });
    } else {
      selectText();
      try { done(document.execCommand('copy') ? 'Copied' : 'Press Ctrl+C'); } catch (e) { done('Press Ctrl+C'); }
    }
  });
})();
