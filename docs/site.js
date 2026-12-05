// The only script on the page: clicking the command selects it so you can copy it yourself.
// It only changes the text selection: nothing is copied for you and nothing is sent anywhere.
(function () {
  var source = document.getElementById('cmd');
  if (!source) return;
  source.addEventListener('click', function () {
    var range = document.createRange();
    range.selectNodeContents(source);
    var sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(range);
  });
})();
