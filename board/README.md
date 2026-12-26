# External reset and output interlock

This optional circuit sits outside qed_top. The current core layout does
not include it. It needs an independent power source, a supervisor clock,
a power-on reset and trusted monitors for the core supply and core clock.
It contains no analog detection logic.

Connect core_rst_n to the chip's rst_n. Route the chip's MISO, output
enable, ready, response and both alert pins through the interlock. Use its
outputs on the host side. The board must disable the outgoing driver
when oe_o is low. Keep the input bus idle throughout reset and recovery.

1. Hold por_n low during supervisor startup. A low level on por_n,
   supply_ok_i or clock_ok_i forces core reset, disables the driver,
   suppresses ready and response, and requests an alert. The digital path
   to these outputs requires no core clock edge.
2. Once all three inputs are high, wait two supervisor clocks. A trusted
   controller synchronous to the supervisor then drives restart_i low
   for at least one clock and high for at least one clock. A stale high
   cannot enable the chip. Keep the controller and monitor outputs out of
   the host's untrusted software domain.
3. Wait for core reset release and RNG startup. Discard all in-flight
   responses. Reset starts a new session and clears the on-chip budgets.
   The trusted host must independently enforce recovery and key policy
   across resets. Reauthenticate before provisioning.

## Verification boundary

    python3 scripts/regress.py -j 2 interlock

Two solvers checked the sampled logic against an independent history
of monitor levels and authorization after initial power-on reset. A cover
reached run, trip and restart. Removing the low-before-high requirement
produced a counterexample. The SPI simulation provisions both copies,
halts the core clock while output is enabled, then separately reports
clock loss and supply failure. It checks the gated outputs, all three
internal resets, payload and both shares of both long-term keys before
the next core edge. Each monitor recovers with restart still high.

In this simulation power remains valid and the fault reports are digital
inputs. The circuit does not guarantee detection, reset pulse width or
physical clearing during a real power collapse. Hardware evaluation must
verify the monitors, isolation cells, safe power sequencing, asynchronous
reset timing, metastability margins and trip-to-inhibit delay. Common
failures of the supervisor and core remain outside this test.
