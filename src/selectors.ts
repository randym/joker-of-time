/**
 * Every selector and site fact of King of Time's recorder (My Recorder 1.4.23, its script saved at
 * mock-site/reference/js/main.min.js) and of the timecard its menu leads to.
 */

export const RECORDER = {
  accountWindow: ".modal-window-account",
  accountId: ".modal-window-account #id",
  accountPassword: ".modal-window-account #password",
  accountOk: ".modal-window-account .btn-control-message",
  employeeName: "#employee_name",
  menuIcon: "#menu_icon",
  timecardMenuItem: "ul#menu a:has-text('タイムカード')",
  clockIn: "ul#buttons .record-clock-in",
  clockOut: "ul#buttons .record-clock-out",
} as const;

export const TIMECARD = {
  table: ".htBlock-adjastableTableF table, .htBlock-adjastableTableF_inner table",
  rows: "tbody tr",
  date: "td[data-ht-sort-index='WORK_DAY'], td.htBlock-scrollTable_day",
  workDayType: "td[data-ht-sort-index='WORK_DAY_TYPE'], td.work_day_type",
  start: "td[data-ht-sort-index='START_TIMERECORD']",
  end: "td[data-ht-sort-index='END_TIMERECORD']",
  // Its message, from the saved page (mock-site/reference/kot-timecard-session-expired.html): the page shows other
  // dialogs over a readable table too.
  sessionExpired: ".htBlock-dialog_message:has-text('Your session has expired')",
} as const;

/** The recorder's gateway, and each request the recorder sends it, known by its form fields. */
export const GATEWAY = {
  path: "/gateway/bprgateway",
  isSignIn: (fields: URLSearchParams) => fields.get("page_id") === "account_verify",
  isLoadCheck: (fields: URLSearchParams) =>
    !fields.has("page_id") && fields.has("timerecorder_id") && !fields.has("credential_code"),
  isTimecardLink: (fields: URLSearchParams) =>
    fields.has("input_hash") && fields.has("timestamp") && !fields.has("credential_code"),
  isPunch: (fields: URLSearchParams) => fields.has("credential_code") && !fields.has("record_timestamp"),
  /** NG with this code: the site is failing (the recorder saves a punch answered so, to resend it). */
  siteFailureCode: "998",
  /** Sign-in NG codes as the recorder's script reads them (contract.ts has the whole mapping). */
  signInTwoFactorCodes: ["112", "113"],
  signInRefusedCodes: ["002", "003", "004", "005", "006", "007", "008", "009", "010", "011", "012", "101", "102", "110"],
};

/** localStorage key of the recorder's saved sign-in, written once a sign-in is accepted (main.min.js:415, 4620). */
export const SAVED_SIGN_IN_KEY = "PARSONAL_BROWSER_RECORDER@SETTING";

/** localStorage keys of the punches the recorder saved to resend on its next load: every account's queue (the
 * account's token is the key's suffix), and the _TMP and count queues, which it resends the same way. */
export const SAVED_PUNCH_KEY_PREFIXES = [
  "PARSONAL_BROWSER_RECORDER@LOCAL_RECORD",
  "PARSONAL_BROWSER_RECORDER@LOCAL_COUNT",
];
