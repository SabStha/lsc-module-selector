# Isilon SNMP test kit / Isilon SNMP 疎通テストキット

Read-only check that a Dell EMC Isilon / PowerScale (OneFS) cluster answers the SNMP OIDs you
plan to monitor in LogStare Collector. It only sends SNMP GET/WALK requests and changes nothing.

LogStare Collector で監視する前に、Linux VM から Isilon の OID が本当に取得できるか、
型（Integer / Counter64 / STRING）と値の意味を確認するためのツールです（読み取りのみ）。

## 1. Prepare the Linux VM / 準備

```bash
# RHEL / AlmaLinux / Rocky
sudo dnf install -y net-snmp-utils
# Ubuntu / Debian
sudo apt install -y snmp
```

The VM must reach each Isilon node IP on **UDP 161**. VM から各ノード IP の UDP 161 に届くこと。
On the Isilon side SNMP must be enabled (`isi snmp settings view`) and v2c (or a v3 user) configured.

## 2. Download / ダウンロード

```bash
curl -LO https://sabstha.github.io/lsc-module-selector/tools/isilon-snmp-test.tar.gz
tar xzf isilon-snmp-test.tar.gz
cd isilon-snmp-test
chmod +x isilon-snmp-test.sh
```

## 3. Run / 実行

```bash
# simplest: it asks for IP and community
./isilon-snmp-test.sh

# all 4 nodes, v2c (single quotes if the community contains $ or !)
./isilon-snmp-test.sh -h 10.0.0.11,10.0.0.12,10.0.0.13,10.0.0.14 -c 'your-community'

# SNMPv3
./isilon-snmp-test.sh -h 10.0.0.11 -v 3 -u snmpuser -l authPriv -a SHA -A 'authpass' -x AES -X 'privpass'
```

## 4. What it checks / 確認内容

| # | Check | OID |
|---|-------|-----|
| 1 | SNMP answers at all (sysDescr, **sysObjectID**, sysName, uptime) | 1.3.6.1.2.1.1.x.0 |
| 2 | クラスター正常性 clusterHealth (0 ok / 1 attn / 2 down / 3 invalid) | 1.3.6.1.4.1.12124.1.1.2.0 |
| 2 | ノード数 nodeCount (expects 4), configured / online / offline nodes | 1.3.6.1.4.1.12124.1.1.4.0 – .7.0 |
| 3 | 総容量 / 使用容量 / 使用可能容量 / 空き容量 — type must be **Counter64** | 1.3.6.1.4.1.12124.1.3.1.0 – .4.0 |
| 3 | Proves SNMP **v1 cannot** read the 64-bit values → register the device as **v2c/v3** in LSC | |
| 4 | ノード状態 nodeHealth for the node you queried | 1.3.6.1.4.1.12124.2.1.x.0 |
| 5 | ディスク障害 disk table walk + status summary | 1.3.6.1.4.1.12124.2.52.1 |
| 6 | Full ISILON-MIB walk saved for choosing LSC modules | 1.3.6.1.4.1.12124 |

Node-level OIDs (#4, #5) describe **only the node you query** — pass every node IP with `-h`.

## 5. Results / 結果

`results/<date-time>/report.txt` plus walk files. Credentials are never written to the report.
**The results contain customer device information — do not upload them publicly.**
結果には顧客機器の情報が含まれます。公開しないでください。

Exit code: 0 = no FAIL, 1 = at least one FAIL.

---
Personal study tool, AI-assisted. Not an official LogStare / SecuAvail or Dell tool.
Disk-table column meanings are from the public ISILON-MIB and should be confirmed against the walk file.
