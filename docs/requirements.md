# Requirements: Customer Churn and Retention

*Fictional scenario written for a portfolio project.*

## Problem

A subscription software company is growing, but it loses customers every month. Teams disagree about why, and marketing wants to send a discount to everyone. Leaders need to know where to act and whether a discount would pay off.

## Stakeholders

| Stakeholder | Needs to decide |
|---|---|
| Head of Customer Success | Which customers to contact this week |
| Product manager | Whether to invest in the setup experience |
| Finance | Whether a discount pays for itself |
| Billing operations | How to handle failed payments |

## Metric definitions

| Metric | Definition |
|---|---|
| MRR | Monthly recurring revenue: the monthly price of every active plan |
| Churn month | The month of a customer's life in which they first cancel. Month 1 starts at signup |
| Monthly churn rate | Cancellations divided by total months of customer time |
| Retention curve | The share of customers still active after each month, counting only customers who signed up early enough to be measured |
| Usage drop | Active days this month are at least 40% below the prior three-month average |
| Break-even save rate | The share of leaving customers an offer must keep to cover its cost |

## User stories

**US-1.** As the Head of Customer Success, I want customers grouped by risk, so that my team contacts the right ones first.
- Given a past date, when the score is tested, then it uses only information available on that date.
- *Delivered by:* Q8, Q8b, Q9

**US-2.** As a product manager, I want early churn split by setup, so that I can decide whether to improve it.
- Given a customer who signed up less than 3 months ago, when early churn is measured, then they are left out.
- *Delivered by:* Q2, Q3, Q4

**US-3.** As a finance manager, I want the break-even point of a discount, so that I don't approve one that loses money.
- Given a customer who would have stayed anyway, when the offer is costed, then their discount still counts as a cost.
- *Delivered by:* Q10

**US-4.** As a billing manager, I want to know how much revenue is lost to failed payments, so that I can justify fixing them.
- *Delivered by:* Q7

## Open questions for stakeholders

1. How many times is a failed card retried today, and over how many days?
2. Does a customer who returns count as new or won back?
3. Which cancellation reasons are chosen by the customer, and which are entered by staff?
