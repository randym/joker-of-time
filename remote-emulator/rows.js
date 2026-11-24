"use strict";

/**
 * The timecard's rows as the mock serves them, made up in the saved page's structure: the days of one period, today's
 * and yesterday's as the state says, the others as the real timecard shows them.
 */
const DAY_NAMES = ["日", "月", "火", "水", "木", "金", "土"];

function pad(number) {
  return String(number).padStart(2, "0");
}

function sameDay(one, other) {
  return (
    one.getFullYear() === other.getFullYear() && one.getMonth() === other.getMonth() && one.getDate() === other.getDate()
  );
}

function dayBefore(date) {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate() - 1);
}

function timeCell(time) {
  return time ? `<span class="specific-normal_record_sign">C</span>${time}<br>` : "";
}

function dayRow(date, [workDayType, startTime, endTime]) {
  const label = `${pad(date.getMonth() + 1)}/${pad(date.getDate())}（${DAY_NAMES[date.getDay()]}）`;
  return [
    "            <tr>",
    '              <td class="htBlock-adjastableTableF_actionRow">...</td>',
    `              <td class="htBlock-scrollTable_day" data-ht-sort-index="WORK_DAY"><p>${label}</p></td>`,
    '              <td class="schedule specific-timecard_schedule" data-ht-sort-index="SCHEDULE"><p>--</p></td>',
    `              <td class="work_day_type" data-ht-sort-index="WORK_DAY_TYPE"><p>${workDayType}</p></td>`,
    `              <td class="start_end_timerecord" data-ht-sort-index="START_TIMERECORD"><p>${timeCell(startTime)}</p></td>`,
    `              <td class="start_end_timerecord" data-ht-sort-index="END_TIMERECORD"><p>${timeCell(endTime)}</p></td>`,
    "            </tr>",
  ].join("\n");
}

// Today as the state says: a working day shows a blank type until its first punch, then 平日.
function todayEntries(timecard) {
  if (!timecard.workingDay) return ["法定外休日", timecard.startTime, timecard.endTime];
  return [timecard.startTime ? "平日" : "", timecard.startTime, timecard.endTime];
}

// The other days as the real timecard shows them: weekends off, past weekdays worked, future days blank.
function otherDayEntries(date, today) {
  if (date.getDay() === 0) return ["法定休日", null, null];
  if (date.getDay() === 6) return ["法定外休日", null, null];
  if (date < today) return ["平日", "09:00", "18:00"];
  return ["", null, null];
}

function dayEntries(date, today, timecard) {
  if (sameDay(date, today)) return todayEntries(timecard);
  const { yesterday } = timecard;
  if (yesterday && sameDay(date, dayBefore(today))) return ["平日", yesterday.startTime, yesterday.endTime];
  return otherDayEntries(date, today);
}

/** The rows of the days from first to last, both included. */
function periodRows(first, last, today, timecard) {
  const rows = [];
  for (let date = first; date <= last; date = new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1)) {
    rows.push(dayRow(date, dayEntries(date, today, timecard)));
  }
  return rows.join("\n");
}

/**
 * The period that holds today, and the one before it: today's month, or, when the state says the period begins
 * today, four weeks from today, as on a period's first day, when yesterday is on the period before.
 */
function periods(today, timecard) {
  if (timecard.periodBeginsToday) {
    const start = new Date(today.getFullYear(), today.getMonth(), today.getDate());
    return {
      current: [start, new Date(start.getFullYear(), start.getMonth(), start.getDate() + 27)],
      previous: [new Date(start.getFullYear(), start.getMonth(), start.getDate() - 28), dayBefore(start)],
    };
  }
  return {
    current: [new Date(today.getFullYear(), today.getMonth(), 1), new Date(today.getFullYear(), today.getMonth() + 1, 0)],
    previous: [new Date(today.getFullYear(), today.getMonth() - 1, 1), new Date(today.getFullYear(), today.getMonth(), 0)],
  };
}

/** This month's rows, for the recorder's own timecard page. */
function monthRows(today, timecard) {
  const [first, last] = periods(today, { ...timecard, periodBeginsToday: false }).current;
  return periodRows(first, last, today, timecard);
}

module.exports = { periodRows, periods, monthRows };
