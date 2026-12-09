# <Framework> guide

Template for a framework guide. Copy it to `docs/frameworks/<framework>.md`, keep these six sections with these titles, and delete these instructions. Aim for 250 lines or fewer. Use plain words instead of experiment labels, placeholders such as `<central-host>` and `<site>` instead of real addresses and names, and link to [cost and efficiency](../cost-and-efficiency.md) and [results](../results/README.md) instead of repeating their numbers.

## 1. Summary

- The tested framework version, and what the adapter does in two sentences.
- How new training code reaches the hospitals.
- At most six key numbers in one table, each with its source. Label measured values "On the reference testbed".

## 2. How it works

- The parts on the server side: the adapter and what it runs inside the framework server. Explain each framework term once.
- One round, step by step, from `dispatch` to the envelopes.
- What runs at a hospital: walk through `clients/<framework>/` with the essential lines, marking what is the framework's standard pattern and what the [client contract](../client-contract.md) adds.
- How a site is identified, how it gets its data, and how a new library version reaches it.

## 3. Set it up with your own <Framework> server

- Requirements, the steps on the server side, the steps at a hospital, the credentials and who makes them, and how to verify the result.
- One sentence with a link to `deploy/<framework>-vm/README.md` for the reference testbed.

## 4. Configuration

- Ports, environment variables and options, as tables.

## 5. Limits and known issues

- A table "Limits of <Framework> <version>" with the columns Limit, Cause, What to do: only what the software does on any hardware.
- A table "Measured on the reference testbed" with the columns What, Value on the testbed, What it depends on: times, memory and largest sizes. Above it, the sentence that names the testbed's hardware, as in the existing guides.
- One line on how readers measure their own values. Future work belongs in [limitations and future work](../limitations-and-future-work.md).

## 6. Troubleshooting

- A table: symptom, cause, fix.
