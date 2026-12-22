# LSC Module Selector

An interactive, single-page guide for choosing the right LogStare Collector (LSC) monitoring
module for a given SNMP OID, with a learning lab and a simulation view.

**Live page:** https://sabstha.github.io/lsc-module-selector/

- Personal study notes, AI-assisted. Not an official LogStare / SecuAvail document.
- Contains no vendor module files (`.plg2` / `.plg1`), no module source code and no keys.
  Module behaviour is described in my own words.
- Always verify in a lab before changing a production monitor.

## Isilon A200 setting sheet

Copy-and-paste values for LSC monitoring items (cluster health, node count, capacity %): https://sabstha.github.io/lsc-module-selector/isilon.html

## Tools

- **[Copy & paste commands](https://sabstha.github.io/lsc-module-selector/copy.html)** for the Linux VM.
- **[Isilon SNMP test kit](tools/isilon-snmp-test/)**: read-only Linux script that checks a Dell EMC
  Isilon / PowerScale cluster answers the SNMP OIDs used for LSC monitoring (cluster health, nodes,
  64-bit capacity, node and disk status).
  Download: `curl -LO https://sabstha.github.io/lsc-module-selector/tools/isilon-snmp-test.tar.gz`
