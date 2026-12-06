import { HDNodeWallet, Wallet } from "ethers/wallet";
import { Transaction } from "ethers/transaction";
import { getAddress } from "ethers/address";
import { formatEther, getBigInt, parseEther, toBeHex } from "ethers/utils";

window.ethers = Object.freeze({
  HDNodeWallet,
  Wallet,
  Transaction,
  formatEther,
  getAddress,
  getBigInt,
  parseEther,
  toBeHex
});
