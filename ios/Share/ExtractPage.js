// Runs inside Safari when you choose "Read with Lark": hands over the page as it is on screen,
// so sites that build their chapters with JavaScript still work.
var Action = function() {};
Action.prototype = {
  run: function(arguments) {
    var root = document.querySelector("article, main, [role=main]") || document.body;
    arguments.completionFunction({
      "url": document.URL,
      "title": document.title,
      "text": root.innerText
    });
  },
  finalize: function(arguments) {}
};
var ExtensionPreprocessingJS = new Action;
