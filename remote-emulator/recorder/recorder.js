// The mock's My Recorder. It does what the real recorder's script does (mock-site/reference/js/main.min.js), in
// little: signs in through its gateway and keeps the sign-in in localStorage, checks a saved sign-in on every load,
// punches, saves a punch it could not send and resends saved punches after a sign-in or a load check, and opens the
// timecard from its menu.
(function () {
  "use strict";

  var GATEWAY = "/gateway/bprgateway";
  var REQUEST_TIMEOUT_MS = 60000;
  var SETTING_KEY = "PARSONAL_BROWSER_RECORDER@SETTING";
  var LOCAL_RECORD_KEY = "PARSONAL_BROWSER_RECORDER@LOCAL_RECORD";

  var menuIcon = document.getElementById("menu_icon");
  var menu = document.getElementById("menu");
  var employeeName = document.getElementById("employee_name");
  var buttons = document.getElementById("buttons");
  var notification = document.getElementById("notification_content");
  var modalWrapper = document.getElementById("modal_wrapper");
  var modalWindow = document.getElementById("modal_window");

  function load(key) {
    var saved = localStorage.getItem(key);
    return saved ? JSON.parse(saved) : null;
  }

  function save(key, value) {
    localStorage.setItem(key, JSON.stringify(value));
  }

  function timestamp() {
    return new Date().toISOString();
  }

  function post(fields, onAnswer, onFailure, address) {
    var request = new XMLHttpRequest();
    request.open("POST", address || GATEWAY);
    request.timeout = REQUEST_TIMEOUT_MS;
    request.setRequestHeader("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8");
    request.onload = function () {
      if (request.status !== 200) {
        onFailure();
        return;
      }
      var answer;
      try {
        answer = JSON.parse(request.responseText);
      } catch (error) {
        onFailure();
        return;
      }
      onAnswer(answer);
    };
    request.onerror = onFailure;
    request.ontimeout = onFailure;
    request.send(new URLSearchParams(fields).toString());
  }

  function notify(message) {
    notification.textContent = message;
  }

  function hideModal() {
    modalWrapper.style.display = "none";
    modalWindow.className = "modal-window";
    modalWindow.innerHTML = "";
  }

  function showAccountWindow() {
    modalWindow.className = "modal-window modal-window-account";
    modalWindow.innerHTML =
      '<div class="container">' +
      '<p class="modal-title text-middle">Please enter ID and password</p>' +
      '<div class="item-wrapper"><div class="item-title">ID</div><input type="text" id="id" class="input-text"></div>' +
      '<div class="item-wrapper"><div class="item-title">Password</div><input type="password" id="password" class="input-text"></div>' +
      '<div class="btn-control-outer btn-control-outer-size-short align-right">' +
      '<div class="btn-control-inner btn-control-inner-size-short"><div class="btn-control-message">OK</div></div>' +
      "</div></div>";
    modalWrapper.style.display = "block";
    modalWindow.querySelector(".btn-control-outer").addEventListener("click", function () {
      signIn(document.getElementById("id").value, document.getElementById("password").value);
    });
  }

  function showSignedIn(userData) {
    hideModal();
    employeeName.textContent = userData.user.name;
    buttons.innerHTML = "";
    userData.timerecorder.record_button.forEach(function (button) {
      var item = document.createElement("li");
      item.innerHTML =
        '<div id="record_' + button.id + '" class="record-btn-outer">' +
        '<div class="record-btn-inner ' + (button.mark === "1" ? "record-clock-in" : "record-clock-out") + '">' +
        '<div class="record-btn-message text-bold">' + button.name + "</div></div></div>";
      item.firstChild.addEventListener("click", function () {
        punch(userData, button);
      });
      buttons.appendChild(item);
    });
    menu.innerHTML = '<li class="menu-item"><a href="#" class="text-middle">タイムカード</a></li>';
    menu.querySelector("a").addEventListener("click", function (event) {
      event.preventDefault();
      menu.style.display = "none";
      openTimecard(userData);
    });
  }

  function signIn(id, password) {
    post(
      { page_id: "account_verify", account: id, password: password },
      function (answer) {
        if (answer.result !== "OK") {
          alert("Failed to authenticate. Please check your ID and password.");
          showAccountWindow();
          return;
        }
        save(SETTING_KEY, answer.user_data);
        showSignedIn(answer.user_data);
        sendSavedPunches(answer.user_data);
      },
      function () {
        alert("Failed to access to server.");
        showAccountWindow();
      },
      // The real recorder posts to its own gateway address, which need not be the page's.
      window.SIGN_IN_GATEWAY
    );
  }

  function checkSavedSignIn(userData) {
    post(
      { token: userData.token.token_a, user_token: userData.user.user_token, timerecorder_id: "1" },
      function (answer) {
        if (answer.result === "OK") {
          save(SETTING_KEY, answer.user_data);
          showSignedIn(answer.user_data);
          sendSavedPunches(answer.user_data);
          return;
        }
        if (answer.code !== "998") {
          alert("This account cannot be used.");
          showAccountWindow();
          return;
        }
        // As the real recorder: on 998 it carries on with the saved sign-in, unverified.
        showSignedIn(userData);
        sendSavedPunches(userData);
      },
      function () {
        // As the real recorder: with no answer it shows the saved sign-in, unverified.
        showSignedIn(userData);
      }
    );
  }

  function keepForLater(record) {
    var key = LOCAL_RECORD_KEY + "_" + record.user_token;
    var queue = load(key) || [];
    queue.push(record);
    save(key, queue);
  }

  function punch(userData, button) {
    var record = {
      id: button.id,
      credential_code: "40",
      user_token: userData.user.user_token,
      timerecorder_id: "1",
      unique_timestamp: timestamp(),
      token: userData.token.token_b,
    };
    post(
      record,
      function (answer) {
        if (answer.result === "OK") {
          notify(button.name + " recorded.");
          return;
        }
        if (answer.code === "998") keepForLater(record);
        notify("Failed to record.");
      },
      function () {
        keepForLater(record);
        notify("Saved locally; it will be sent later.");
      }
    );
  }

  function sendSavedPunches(userData) {
    Object.keys(localStorage)
      .filter(function (key) {
        return key.indexOf(LOCAL_RECORD_KEY) === 0;
      })
      .forEach(function (key) {
        var queue = load(key) || [];
        localStorage.removeItem(key);
        queue.forEach(function (record) {
          record.record_timestamp = record.unique_timestamp;
          record.token = userData.token.token_b;
          post(
            record,
            function (answer) {
              if (answer.result !== "OK") keepForLater(record);
            },
            function () {
              keepForLater(record);
            }
          );
        });
      });
  }

  function openTimecard(userData) {
    post(
      { token: userData.token.token_f, user_token: userData.user.user_token, input_hash: "", timestamp: timestamp() },
      function (answer) {
        if (answer.result !== "OK") {
          notify("Failed to access to server.");
          return;
        }
        window.location.href = location.protocol + "//" + location.host + "/" + answer.location + answer.params;
      },
      function () {
        notify("Failed to access to server.");
      }
    );
  }

  menuIcon.addEventListener("click", function () {
    menu.style.display = menu.style.display === "none" ? "block" : "none";
  });

  buttons.innerHTML = "";
  employeeName.textContent = "";
  menu.innerHTML = "";
  post({ page_id: "get_environment" }, function () {}, function () {});
  var saved = load(SETTING_KEY);
  if (saved) {
    checkSavedSignIn(saved);
  } else {
    showAccountWindow();
  }
})();
