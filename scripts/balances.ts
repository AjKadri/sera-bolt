/** Balance, PQC key and EVM window of each demo account. */
import { fetchPqcStatus } from "@qorechain/sdk";
import { formatEther } from "viem";
import { ROLES, account, net, publicClient, windowStatus } from "./lib.js";

for (const role of ROLES) {
  const acc = await account(role);
  const balance = await publicClient.getBalance({ address: acc.evm as `0x${string}` });
  const pqc = await fetchPqcStatus({ rest: net.rest, address: acc.cosmos });
  const w = await windowStatus(acc);
  console.log(
    `${role.padEnd(9)} ${acc.cosmos}  ${formatEther(balance)} QOR  ` +
      `pqc=${pqc.registered ? "registered" : "none"}  window=${w.found && w.live ? "live" : "none"}`,
  );
}
