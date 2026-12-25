// k6: many bidders on one auction. Bids arrive at a fixed rate whatever the answers take, as real bidders do, and
// every bid is higher than the one before, so the auction's event stream grows by up to RATE events a second.
// Started by run.sh.
import http from 'k6/http';
import { check } from 'k6';
import { Counter, Trend } from 'k6/metrics';
import exec from 'k6/execution';

const tokens = JSON.parse(open('/run/tokens.json'));
const RATE = Number(__ENV.RATE);
const SECONDS = Number(__ENV.DURATION);

const accepted = new Counter('bids_accepted');
const refused = new Counter('bids_refused');
const conflicts = new Counter('bids_given_up_after_conflicts');
const failed = new Counter('bids_failed');
// The answer time per third of the test: does a bid get slower as the auction gets more bids?
const thirds = [1, 2, 3].map((n) => new Trend(`bid_duration_third_${n}`, true));

export const options = {
  scenarios: {
    bids: {
      executor: 'constant-arrival-rate',
      rate: RATE,
      timeUnit: '1s',
      duration: `${SECONDS}s`,
      preAllocatedVUs: 50,
      maxVUs: 200,
    },
  },
  // k6 exits with an error if any of these is not met.
  thresholds: {
    bids_accepted: ['count>0'],
    bids_failed: ['count==0'],
    dropped_iterations: ['count==0'],
  },
  summaryTrendStats: ['med', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const n = exec.scenario.iterationInTest;
  // By the clock, when the bid is sent: iteration numbers fall behind it once k6 has to drop some.
  const third = Math.min(2, Math.floor(exec.scenario.progress * 3));
  const answer = http.post(
    `${__ENV.AUCTION_URL}/api/v1/auctions/${__ENV.AUCTION_ID}/bids`,
    JSON.stringify({ maxAmount: 200 + n * 150 }),
    {
      headers: {
        'Content-Type': 'application/json',
        'X-Tenant-Id': 'avto',
        Authorization: `Bearer ${tokens[n % tokens.length]}`,
      },
      // 409 is an answer, not a failure: too low by now, or lost to other bids.
      responseCallback: http.expectedStatuses(200, 409),
    },
  );
  if (answer.status === 200 || answer.status === 409) {
    thirds[third].add(answer.timings.duration); // only answers; a refused connection says nothing about bidding
  }
  check(answer, { 'answered with 200 or 409': (r) => r.status === 200 || r.status === 409 });
  if (answer.status === 200) {
    accepted.add(1);
  } else if (answer.status !== 409) {
    failed.add(1);
  } else if (answer.json('code') === 'BID_CONFLICT') {
    conflicts.add(1);
  } else {
    refused.add(1);
  }
}
