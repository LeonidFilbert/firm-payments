# Firm Payments

Bulk payment API for a take-home exercise. This file says how the author and the
assistant work together in this repo, and which conventions the code follows.

## How we work

- Implement what the current message asks for and nothing else. If you spot
  something else worth doing, say it in one line and wait. Don't decide without me.
- When a decision isn't covered by what I told you, stop and ask. Give me the
  options and what each one costs. Don't pick one and carry on.
- No new gems without asking first. The brief says to prefer commonly used libraries.
- One concern per change, so each commit stays reviewable.
- No co-author trailers and no generated-with footers on commits. A body only where
  the subject doesn't carry the reason.

## Conventions

- Money is integer cents everywhere. No Float in any path that touches an amount.
- Domain logic lives in a service object. Controllers read params, call it, render.
- Every balance change is a relative SQL update. No balance is read into Ruby and
  written back.
- The guarded update decides whether a request is affordable. The database
  constraints are the floor under it, not the decision.
- RSpec. A spec for a rejected request asserts that nothing was written, not just
  the status code.
