# What the QED-1 checks establish

QED-1 is a research design. It has no comparative security ranking, certification
or operational silicon. The following distinctions matter when evaluating it.

| Threat | Evidence and remaining risk |
|---|---|
| DRAM disturbance | [Rowhammer](https://users.ece.cmu.edu/~omutlu/pub/rowhammer-summary.pdf) depends on DRAM rows. Both audited core maps use standard cells and flip-flops, with no DRAM macro. The host can still hold provisioning material, code and returned secrets in DRAM. System-level protection and host testing remain necessary. |
| Faults during boot | The [GA100 report](https://github.com/dalzyu/pico-ga100vfi) concerns fuse sensing under voltage disturbance. QED-1 has no fuse reader or persistent security configuration. After reset the host must authenticate the device and reestablish trust before provisioning. QED-1 alone cannot authenticate a replacement chip. |
| Common supply or clock faults | The two copies share a supply and a clock. Their time offset and complementary storage do not establish independence under a common disturbance. A stopped clock can prevent a synchronous wipe. Independent power supervision, clock supervision, output inhibition and reset integrity require a physical implementation and measured response bounds. An optional [external interlock](../board/README.md) demonstrates reset and output inhibition given valid monitor signals. The core layout has no physical monitors. |
| A late alarm during a read | Once the shared alarm is visible, the SPI output selects the corresponding bit of the fixed DEAD response. The interface clears both payload buffers and resets both CRC registers on the next edge. Earlier bits cannot be recalled. Discard the entire interrupted response and check alert levels independently of the CRC. |
| Entropy failure | The default model is deterministic. Even an intact physical oscillator loop does not establish entropy. Characterize raw sources over operating conditions, startup, aging and disturbances before making an entropy claim. See [NIST SP 800-90B](https://csrc.nist.gov/pubs/sp/800/90/b/final). |
| Physical extraction and leakage | Register clearing is a digital property. Remanence, side channels, physical tampering, probing and matching faults require separate evaluation. Host provisioning and the external bus remain trusted boundaries. |

The security properties in [SPEC](SPEC.md) are targets unless supported by
the [recorded checks](../README.md). Before deployment, review the final
netlist and layout independently, verify package and board behavior, test
manufactured samples, and publish conditions, coverage and residual risks.
