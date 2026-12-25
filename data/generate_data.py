"""Generate synthetic subscription data (standard library only).

The data is fictional. Patterns are planted on purpose so the SQL has
something to find: customers who skip setup leave early, usage usually falls
before a cancellation, some customers are lost to failed payments, and
annual customers can only leave at renewal. The event export also has
duplicate rows, inconsistent labels, and repeated cancellations.

Usage: python3 data/generate_data.py
"""
import calendar
import csv
import random
from datetime import date, timedelta
from pathlib import Path

random.seed(21)
OUT = Path(__file__).resolve().parent
START, AS_OF = date(2024, 1, 1), date(2025, 12, 31)
N_CUSTOMERS = 8_000
MONTH = 30.4375
PLANS = ["Starter", "Team", "Business"]
PRICE = {"Starter": 29, "Team": 99, "Business": 299}
LEAVE = {"Starter": 0.040, "Team": 0.026, "Business": 0.015}  # monthly chance
CHANNELS = {"Organic": (0.38, 1.0), "Paid Search": (0.27, 1.2), "Partner": (0.15, 0.7), "Promo": (0.20, 1.6)}


def write(name, header, rows):
    with open(OUT / name, "w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(header)
        w.writerows(rows)
    print(f"{name}: {len(rows):,} rows")


def after(day, months):
    return day + timedelta(days=round(months * MONTH))


customers, events, invoices, usage = [], [], [], []
for cid in range(1, N_CUSTOMERS + 1):
    signup = START + timedelta(days=int((AS_OF - START).days * random.random() ** 0.8))
    plan = random.choices(PLANS, [50, 35, 15])[0]
    channel = random.choices(list(CHANNELS), [c[0] for c in CHANNELS.values()])[0]
    contract = "Annual" if random.random() < {"Starter": 0.12, "Team": 0.28, "Business": 0.50}[plan] else "Monthly"
    setup = random.random() < 0.62
    setup_date = signup + timedelta(days=random.randint(0, 13)) if setup else None
    customers.append((cid, signup, channel, contract, setup_date or ""))
    habit = max(4, random.gauss(14, 4))

    start, kind = signup, "start"
    while start and start <= AS_OF:
        events.append((cid, start, kind, plan, ""))
        cancel = reason = None
        k = 0
        while cancel is None and after(start, k) <= AS_OF:
            bill = after(start, k)
            failed = random.random() < 0.035
            invoices.append((cid, bill, PRICE[plan], "failed" if failed else "paid"))
            if failed:
                retry = bill + timedelta(days=5)
                if random.random() < 0.70:
                    invoices.append((cid, retry, PRICE[plan], "paid"))
                else:
                    invoices.append((cid, retry, PRICE[plan], "failed"))
                    cancel, reason = bill + timedelta(days=20), "Payment failed"
                    break
            chance = LEAVE[plan] * CHANNELS[channel][1]
            if k < 3 and kind == "start":
                chance *= 1.3 if setup else 3.4
            if contract == "Annual":  # can only leave at renewal
                chance = min(0.6, LEAVE[plan] * 7 * CHANNELS[channel][1]) if k % 12 == 11 else 0
            if random.random() < chance:
                cancel = bill + timedelta(days=random.randint(20, 29))
                reason = random.choices(["Not using it", "Too expensive", "Missing features", "Switched to competitor"],
                                        [38, 30, 17, 15])[0]
                break
            r = random.random()
            changed = bill + timedelta(days=random.randint(3, 25))
            i = PLANS.index(plan)
            if changed <= AS_OF and r < 0.012 and i < 2:
                plan = PLANS[i + 1]
                events.append((cid, changed, "upgrade", plan, ""))
            elif changed <= AS_OF and 0.012 <= r < 0.019 and i > 0:
                plan = PLANS[i - 1]
                events.append((cid, changed, "downgrade", plan, ""))
            k += 1

        # Monthly usage. Most voluntary cancellations follow a decline.
        end = min(cancel or AS_OF, AS_OF)
        fades = reason not in (None, "Payment failed") and random.random() < 0.72
        y, m = start.year, start.month
        while date(y, m, 1) <= end:
            size = calendar.monthrange(y, m)[1]
            first, last = max(start, date(y, m, 1)), min(end, date(y, m, size))
            share = ((last - first).days + 1) / size
            level = habit * random.gauss(1, 0.16)
            if fades:
                gap = (cancel.year - y) * 12 + cancel.month - m
                level *= {0: 0.25, 1: 0.45, 2: 0.70}.get(gap, 1)
            elif random.random() < 0.035:  # a quiet month that means nothing
                level *= 0.45
            usage.append((cid, date(y, m, 1), max(0, min(size, round(level * share)))))
            y, m = (y + 1, 1) if m == 12 else (y, m + 1)

        start = None
        if cancel and cancel <= AS_OF:
            events.append((cid, cancel, "cancel", plan, reason))
            if random.random() < 0.02:  # cancellation logged again days later
                again = cancel + timedelta(days=random.randint(1, 5))
                if again <= AS_OF:
                    events.append((cid, again, "cancel", plan, reason))
            if random.random() < 0.07:
                start, kind = cancel + timedelta(days=random.randint(40, 150)), "reactivate"

dirty = []
for cid, day, kind, plan, reason in events:
    r = random.random()
    label = kind.upper() if r < 0.02 else f" {kind.title()}" if r < 0.04 else kind
    dirty.append((cid, day, label, plan, reason))
    if random.random() < 0.01:
        dirty.append((cid, day, label, plan, reason))
dirty = [(i, *row) for i, row in enumerate(sorted(dirty, key=lambda e: (e[1], e[0])), 1)]

write("customers.csv", ["customer_id", "signup_date", "channel", "contract", "setup_completed_date"], customers)
write("subscription_events.csv", ["event_id", "customer_id", "event_date", "event_type", "plan", "cancel_reason"], dirty)
write("invoices.csv", ["customer_id", "attempt_date", "amount", "status"],
      sorted((r for r in invoices if r[1] <= AS_OF), key=lambda r: (r[0], r[1])))
write("usage_monthly.csv", ["customer_id", "usage_month", "active_days"], usage)
