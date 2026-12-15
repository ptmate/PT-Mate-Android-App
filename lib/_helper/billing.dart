import 'package:intl/intl.dart';
import 'package:ptmate_client/_data/models.dart';
import 'package:ptmate_client/_data/variables.dart';

class HelperBill {
  static bool _isSubscriptionActive(ModelDebit sub) {
    return sub.pause.isEmpty &&
        sub.status != "trialing" &&
        sub.status != "unpaid" &&
        sub.status != "canceled";
  }

  static bool _planMatches(List products, ModelDebit sub) {
    return products.isEmpty ||
        products.contains(sub.plan) ||
        (sub.product.isNotEmpty && products.contains(sub.product));
  }

  /// Resolves the billing cycle window [start, end) containing [targetDate]
  /// and the `done` count applicable to that window.
  static ({DateTime start, DateTime end, int usedDone})
      resolveCycleWindowForTarget(ModelDebit sub, DateTime targetDate) {
    final int interval = sub.interval > 0 ? sub.interval : 1;

    DateTime start;
    DateTime end = sub.next;

    if (sub.cycle == "month") {
      start = DateTime(sub.next.year, sub.next.month - interval, sub.next.day,
          sub.next.hour, sub.next.minute, sub.next.second);
      while (!targetDate.isBefore(end)) {
        start = end;
        end = DateTime(end.year, end.month + interval, end.day, end.hour,
            end.minute, end.second);
      }
    } else {
      final int daysPerPeriod = sub.cycle == "fortnight" ? 14 : 7;
      final Duration period = Duration(days: daysPerPeriod * interval);
      start = sub.next.subtract(period);
      while (!targetDate.isBefore(end)) {
        start = end;
        end = end.add(period);
      }
    }

    // `sub.done` only applies to the current cycle ending at `sub.next`
    final int usedDone = (end == sub.next) ? sub.done : 0;
    return (start: start, end: end, usedDone: usedDone);
  }

  /// Evaluates group class booking eligibility for [clientId] on [targetDate].
  /// Negative `total` means the member can book; `total >= 0` means blocked.
  static ({int num, int sessions, int total}) evaluateGroupBooking({
    required String clientId,
    required DateTime targetDate,
    required List allowedPlans,
    String? excludeSessionId,
    DateTime? now,
  }) {
    if (!GlobalData.space.limitBooking) {
      return (num: -10000, sessions: 0, total: -10000);
    }

    final DateTime currentNow = now ?? DateTime.now();

    // 1. Active Unlimited Group Subscription or active Trial
    for (var sub in GlobalData.debits) {
      final bool accountMatches =
          sub.account.isEmpty || sub.account == clientId;
      final bool isUnlimitedSub = sub.group &&
          sub.sessions == 0 &&
          _planMatches(allowedPlans, sub) &&
          accountMatches &&
          _isSubscriptionActive(sub);
      final bool isActiveTrial = sub.id == "trial" &&
          accountMatches &&
          sub.pause.isEmpty &&
          sub.next.isAfter(currentNow);

      if (isUnlimitedSub || isActiveTrial) {
        return (num: -10000, sessions: 0, total: -10000);
      }
    }

    // 2. Paid/unpaid Group Session Credits (packs)
    // Convention: done - paid (negative = available credits, positive = owed debt)
    int packBalance = 0;
    for (var pack in GlobalData.packs) {
      final bool productAllowed =
          allowedPlans.isEmpty || allowedPlans.contains(pack.product);
      final bool accountMatches =
          pack.account.isEmpty || pack.account == clientId;
      final bool notExpired =
          !pack.expires || pack.expiry.isAfter(currentNow);
      if (pack.group && productAllowed && accountMatches && notExpired) {
        packBalance += (pack.done - pack.paid);
      }
    }

    // 3. Capped Group Subscriptions (sessions > 0) for targetDate's cycle window
    int subAllowanceBeforeBookings = 0;
    int maxBookedInWindow = 0;
    for (var sub in GlobalData.debits) {
      final bool accountMatches =
          sub.account.isEmpty || sub.account == clientId;
      if (sub.group &&
          sub.sessions > 0 &&
          _planMatches(allowedPlans, sub) &&
          accountMatches &&
          _isSubscriptionActive(sub)) {
        final window = resolveCycleWindowForTarget(sub, targetDate);
        int bookedInWindow = 0;
        for (var s in GlobalData.sessions) {
          if (s.id != excludeSessionId &&
              s.type == "group" &&
              !s.availability &&
              s.clients.contains(clientId) &&
              s.date.isAfter(currentNow) &&
              !s.date.isBefore(window.start) &&
              s.date.isBefore(window.end)) {
            bookedInWindow += 1;
          }
        }
        final int cycleAllowance =
            (sub.sessions - window.usedDone).clamp(0, sub.sessions);
        subAllowanceBeforeBookings += cycleAllowance;
        if (bookedInWindow > maxBookedInWindow) {
          maxBookedInWindow = bookedInWindow;
        }
      }
    }

    final int num = packBalance - subAllowanceBeforeBookings;
    final int total = num + maxBookedInWindow;
    return (num: num, sessions: maxBookedInWindow, total: total);
  }

  static int getUnpaid(group, id, date, products) {
    if (group == true) {
      return evaluateGroupBooking(
        clientId: id.toString(),
        targetDate: date is DateTime ? date : DateTime.now(),
        allowedPlans: products is List ? products : const [],
      ).total;
    }

    var number = 0;
    for (var item in GlobalData.packs) {
      if (products.length == 0 || products.contains(item.product)) {
        if (item.group == group && (item.account == "" || item.account == id)) {
          if (!item.expires || (item.expires && item.expiry.isAfter(date))) {
            var tmp = item.done - item.paid;
            number += tmp;
          }
        }
      }
    }
    return number;
  }

  static int getAvailable(group, id) {
    var more = 0;
    var num = 0;
    var nump = 0;
    var numt = 0;

    var family = false;
    if (GlobalData.space.linked.length > 0) {
      family = true;
    }

    more = getClientSessionDebit(group, "", !family);
    for (var item in GlobalData.packs) {
      if (!family) {
        // Non family
        if (item.group == group) {
          if (!item.expires ||
              (item.expires && item.expiry.isAfter(DateTime.now()))) {
            nump += item.paid;
            numt += item.done;
          }
        }
      } else {
        // Family main account
        if (item.group == group && item.account == id) {
          if (!item.expires ||
              (item.expires && item.expiry.isAfter(DateTime.now()))) {
            nump += item.paid;
            numt += item.done;
          }
        }
      }
    }
    num = numt - nump;
    num -= more;

    return num;
  }

  static int getClientSessionDebit(group, id, strict) {
    var add = 0;
    var current = DateTime.now();

    var family = false;
    if (GlobalData.space.linked.length > 0) {
      family = true;
    }

    for (var item in GlobalData.debits) {
      current = item.next.add(Duration(days: -7));
      if (item.interval > 1) {
        current = item.next.add(Duration(days: -(7 * item.interval)));
      }
      if (item.cycle == "fortnight") {
        current = item.next.add(Duration(days: -14));
      } else if (item.cycle == "month") {
        current = DateTime(item.next.year, item.next.month - 1, item.next.day);
        //current = item.next.add(Duration(days: -30));
        if (item.interval > 1) {
          current = DateTime(
              item.next.year, item.next.month - item.interval, item.next.day);
        }
      }

      if (family && strict) {
        if (item.group == group &&
            item.next.isAfter(DateTime.now()) &&
            current.isBefore(DateTime.now()) &&
            item.status != "trialing" &&
            item.status != "unpaid" &&
            item.pause == "" &&
            item.account == id) {
          add += item.sessions - item.done;
        }
        // For both
        if (!item.group &&
            !group &&
            item.is11 &&
            item.next.isAfter(DateTime.now()) &&
            current.isBefore(DateTime.now()) &&
            item.status != "trialing" &&
            item.status != "unpaid" &&
            item.pause == "" &&
            item.account == id) {
          add += item.sessions11 - item.done11;
        }
      } else {
        if (item.group == group &&
            item.next.isAfter(DateTime.now()) &&
            current.isBefore(DateTime.now()) &&
            item.status != "trialing" &&
            item.status != "unpaid" &&
            item.pause == "" &&
            (item.account == "" || item.account == id)) {
          add += item.sessions - item.done;
        }
        // For both
        if (!item.group &&
            !group &&
            item.is11 &&
            item.next.isAfter(DateTime.now()) &&
            current.isBefore(DateTime.now()) &&
            item.status != "trialing" &&
            item.status != "unpaid" &&
            item.pause == "" &&
            (item.account == "" || item.account == id)) {
          add += item.sessions11 - item.done11;
        }
      }
    }

    if (add < 0) {
      add = 0;
    }
    return add;
  }

  static bool getPackValid(group) {
    bool valid = false;
    for (var item in GlobalData.packs) {
      if (item.group == group && item.done > 0) {
        valid = true;
      }
    }
    DateFormat df = DateFormat("MM/yyyy");
    for (var sub in GlobalData.debits) {
      var sessions = 0;
      sessions = sub.sessions;
      var tot = sessions;
      if (sub.group && sessions > 0 && sub.pause == "") {
        for (var item in GlobalData.sessions) {
          if ((item.type == "group" && group || item.type == "pt" && !group) &&
              df.format(DateTime.now()) == df.format(item.date)) {
            tot -= 1;
          }
        }
      }
      if (tot > 0 && sub.group == group) {
        valid = true;
      }
    }
    for (var sub in GlobalData.debits) {
      var sessions = 0;
      sessions = sub.sessions;
      if (sub.group && sessions == 0) {
        valid = false;
      }
    }
    return valid;
  }
}
