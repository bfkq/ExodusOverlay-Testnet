(() => {
  "use strict";

  const SEPOLIA_CHAIN_ID = 11155111n;
  const buttonIds = ["accountSelect", "networkSelect", "refreshButton", "copyButton", "recipientInput", "amountInput", "maxButton", "reviewButton"];
  const el = Object.fromEntries([
    "shade", "panel", "closeButton", "accountSelect", "networkSelect", "refreshButton",
    "copyButton", "recipientInput", "amountInput", "maxButton", "reviewButton",
    "statusMessage", "balanceValue", "walletAddress", "reviewScreen", "reviewAmount",
    "reviewRecipient", "reviewFee", "reviewTotal", "reviewError", "confirmButton",
    "cancelReviewButton", "cancelReviewTop", "toast"
  ].map((id) => [id, document.getElementById(id)]));

  let mnemonic = null;
  let activeWallet = null;
  let balanceWei = 0n;
  let pendingTransaction = null;
  let sessionGeneration = 0;
  let toastTimer = 0;

  function bridge(message) {
    const handler = window.webkit?.messageHandlers?.wallet;
    if (!handler) return Promise.reject(new Error("The secure wallet bridge is unavailable."));
    return handler.postMessage(message).then((response) => {
      if (!response || response.ok !== true) {
        throw new Error(response?.error || "The wallet request failed.");
      }
      return response;
    });
  }

  function setStatus(message, state = "") {
    el.statusMessage.textContent = message;
    el.statusMessage.classList.toggle("is-error", state === "error");
    el.statusMessage.classList.toggle("is-success", state === "success");
  }

  function setLoading(button, loading) {
    button.classList.toggle("is-loading", loading);
    button.setAttribute("aria-busy", String(loading));
    if (button === el.reviewButton) button.disabled = loading || !activeWallet;
    if (button === el.confirmButton) button.disabled = loading;
    if (button === el.refreshButton || button === el.maxButton) button.disabled = loading || !activeWallet;
  }

  function setWalletControlsEnabled(enabled) {
    for (const id of buttonIds) {
      const control = document.getElementById(id);
      if (control) control.disabled = !enabled;
    }
    el.reviewButton.disabled = !enabled;
  }

  function formatEther(value, decimals = 6) {
    const [whole, fraction = ""] = ethers.formatEther(value).split(".");
    const shownFraction = fraction.slice(0, decimals).replace(/0+$/, "");
    return shownFraction ? `${whole}.${shownFraction}` : whole;
  }

  function shortAddress(address) {
    if (!address) return "Wallet locked";
    return `${address.slice(0, 9)}…${address.slice(-8)}`;
  }

  function showToast(message) {
    el.toast.textContent = message;
    el.toast.classList.add("is-visible");
    window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => el.toast.classList.remove("is-visible"), 2600);
  }

  function requireEthers() {
    if (!window.ethers || !ethers.HDNodeWallet || !ethers.Transaction) {
      throw new Error("The bundled wallet library could not be loaded. Wallet stays locked.");
    }
  }

  async function rpc(method, params) {
    const response = await bridge({ operation: "rpc", method, params });
    return response.result;
  }

  async function assertSepolia() {
    const chainId = BigInt(await rpc("eth_chainId", []));
    if (chainId !== SEPOLIA_CHAIN_ID) {
      throw new Error("The RPC endpoint did not identify as Sepolia. No transaction was signed or sent.");
    }
  }

  function deriveSelectedWallet() {
    if (!mnemonic) throw new Error("Unlock the test wallet first.");
    const accountIndex = Number(el.accountSelect.value);
    if (!Number.isInteger(accountIndex) || accountIndex < 0 || accountIndex > 9) {
      throw new Error("The selected account index is invalid.");
    }
    const path = `m/44'/60'/0'/0/${accountIndex}`;
    activeWallet = ethers.HDNodeWallet.fromPhrase(mnemonic, "", path);
    el.walletAddress.textContent = shortAddress(activeWallet.address);
    el.walletAddress.title = activeWallet.address;
    el.balanceValue.textContent = "—";
    return activeWallet;
  }

  async function updateBalance() {
    const wallet = activeWallet;
    if (!wallet) throw new Error("Unlock the test wallet first.");
    await assertSepolia();
    const result = await rpc("eth_getBalance", [wallet.address, "latest"]);
    const nextBalance = ethers.getBigInt(result);
    if (wallet === activeWallet) {
      balanceWei = nextBalance;
      el.balanceValue.textContent = formatEther(balanceWei);
    }
    return nextBalance;
  }

  async function unlockWallet() {
    requireEthers();
    const generation = ++sessionGeneration;
    setWalletControlsEnabled(false);
    el.balanceValue.textContent = "···";
    el.walletAddress.textContent = "Unlocking device-only wallet";
    setStatus("Authenticate to unlock this Sepolia test wallet…");

    try {
      const stored = await bridge({ operation: "getWallet" });
      if (generation !== sessionGeneration) return;
      if (stored.notFound === true) {
        const freshWallet = ethers.Wallet.createRandom();
        const freshPhrase = freshWallet.mnemonic?.phrase;
        if (!freshPhrase) throw new Error("Local test wallet generation failed.");
        await bridge({ operation: "createWallet", mnemonic: freshPhrase });
        if (generation !== sessionGeneration) return;
        mnemonic = freshPhrase;
        activeWallet = null;
      } else if (typeof stored.mnemonic === "string" && stored.mnemonic.length > 0) {
        mnemonic = stored.mnemonic;
        activeWallet = null;
      } else {
        throw new Error("The Keychain wallet record is invalid. No replacement was created.");
      }

      deriveSelectedWallet();
      await updateBalance();
      if (generation !== sessionGeneration) return;
      setWalletControlsEnabled(true);
      setStatus("Sepolia testnet only · review every transfer");
    } catch (error) {
      if (generation !== sessionGeneration) return;
      mnemonic = null;
      activeWallet = null;
      balanceWei = 0n;
      el.walletAddress.textContent = "Wallet locked";
      el.balanceValue.textContent = "—";
      setWalletControlsEnabled(false);
      setStatus(error instanceof Error ? error.message : "Wallet unlock failed. The wallet remains locked.", "error");
    }
  }

  function lockWallet() {
    sessionGeneration += 1;
    mnemonic = null;
    activeWallet = null;
    balanceWei = 0n;
    pendingTransaction = null;
    el.reviewScreen.hidden = true;
    el.walletAddress.textContent = "Wallet locked";
    el.walletAddress.removeAttribute("title");
    el.balanceValue.textContent = "—";
    el.recipientInput.value = "";
    el.amountInput.value = "";
    el.copyButton.disabled = true;
    setWalletControlsEnabled(false);
    setStatus("Wallet locked · reopen with the two-finger hold");
  }

  async function refreshBalance() {
    if (!activeWallet) return;
    setLoading(el.refreshButton, true);
    try {
      await updateBalance();
      setStatus("Balance refreshed from Sepolia.", "success");
    } catch (error) {
      setStatus(error instanceof Error ? error.message : "Balance refresh failed.", "error");
    } finally {
      setLoading(el.refreshButton, false);
    }
  }

  async function copyAddress() {
    if (!activeWallet) return;
    const address = activeWallet.address;
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(address);
      } else {
        const field = document.createElement("textarea");
        field.value = address;
        field.setAttribute("readonly", "");
        field.style.position = "fixed";
        field.style.opacity = "0";
        document.body.appendChild(field);
        field.select();
        const copied = document.execCommand("copy");
        field.remove();
        if (!copied) throw new Error("Clipboard access was denied.");
      }
      showToast("Test wallet address copied");
    } catch {
      showToast("Could not copy the wallet address");
    }
  }

  async function fillMax() {
    if (!activeWallet) return;
    setLoading(el.maxButton, true);
    try {
      await assertSepolia();
      const [balanceHex, gasPriceHex] = await Promise.all([
        rpc("eth_getBalance", [activeWallet.address, "latest"]),
        rpc("eth_gasPrice", [])
      ]);
      balanceWei = ethers.getBigInt(balanceHex);
      el.balanceValue.textContent = formatEther(balanceWei);
      const gasPrice = ethers.getBigInt(gasPriceHex);
      const reserve = 21000n * gasPrice * 110n / 100n;
      if (balanceWei <= reserve) throw new Error("The balance does not cover the estimated Sepolia fee.");
      el.amountInput.value = ethers.formatEther(balanceWei - reserve);
    } catch (error) {
      setStatus(error instanceof Error ? error.message : "MAX could not be calculated.", "error");
    } finally {
      setLoading(el.maxButton, false);
    }
  }

  async function prepareReview() {
    if (!activeWallet) return;
    setLoading(el.reviewButton, true);
    try {
      const recipient = ethers.getAddress(el.recipientInput.value.trim());
      const value = ethers.parseEther(el.amountInput.value.trim());
      if (value <= 0n) throw new Error("Enter an amount greater than zero.");
      await assertSepolia();

      const request = { from: activeWallet.address, to: recipient, value: ethers.toBeHex(value) };
      const [gasHex, gasPriceHex, nonceHex, balanceHex] = await Promise.all([
        rpc("eth_estimateGas", [request]),
        rpc("eth_gasPrice", []),
        rpc("eth_getTransactionCount", [activeWallet.address, "pending"]),
        rpc("eth_getBalance", [activeWallet.address, "latest"])
      ]);
      const estimatedGas = ethers.getBigInt(gasHex);
      const gasLimit = estimatedGas <= 21000n ? 21000n : (estimatedGas * 110n + 99n) / 100n;
      const gasPrice = ethers.getBigInt(gasPriceHex);
      const nonce = ethers.getBigInt(nonceHex);
      const currentBalance = ethers.getBigInt(balanceHex);
      const estimatedFee = gasLimit * gasPrice;
      if (currentBalance < value + estimatedFee) {
        throw new Error("The available balance does not cover this amount and its estimated fee.");
      }

      pendingTransaction = {
        chainId: SEPOLIA_CHAIN_ID,
        to: recipient,
        value,
        nonce,
        gasLimit,
        gasPrice,
        from: activeWallet.address,
        accountIndex: Number(el.accountSelect.value)
      };
      el.reviewAmount.textContent = formatEther(value, 8);
      el.reviewRecipient.textContent = recipient;
      el.reviewFee.textContent = `≈ ${formatEther(estimatedFee, 8)} ETH`;
      el.reviewTotal.textContent = `≈ ${formatEther(value + estimatedFee, 8)} ETH`;
      el.reviewError.hidden = true;
      el.reviewScreen.hidden = false;
      setStatus("Review the recipient, amount, and estimated fee.");
    } catch (error) {
      setStatus(error instanceof Error ? error.message : "Transaction review could not be prepared.", "error");
    } finally {
      setLoading(el.reviewButton, false);
    }
  }

  function cancelReview() {
    el.reviewScreen.hidden = true;
    el.reviewError.hidden = true;
    pendingTransaction = null;
    if (activeWallet) setStatus("Review cancelled · nothing was signed or sent");
  }

  async function confirmTransaction() {
    if (!activeWallet || !pendingTransaction) return;
    const generation = sessionGeneration;
    const wallet = activeWallet;
    const reviewed = pendingTransaction;
    let ticket = null;
    setLoading(el.confirmButton, true);
    el.reviewError.hidden = true;
    try {
      await assertSepolia();
      const authorization = await bridge({ operation: "authorizeTransaction" });
      ticket = authorization.ticket;
      if (!ticket) throw new Error("Device authentication did not authorize this transaction.");
      if (generation !== sessionGeneration || wallet !== activeWallet) {
        await bridge({ operation: "cancelAuthorization", ticket });
        return;
      }

      const rawTransaction = await wallet.signTransaction({
        chainId: reviewed.chainId,
        nonce: reviewed.nonce,
        to: reviewed.to,
        value: reviewed.value,
        gasLimit: reviewed.gasLimit,
        gasPrice: reviewed.gasPrice,
        type: 0
      });
      const parsed = ethers.Transaction.from(rawTransaction);
      if (parsed.chainId !== SEPOLIA_CHAIN_ID ||
          parsed.from?.toLowerCase() !== reviewed.from.toLowerCase() ||
          parsed.to?.toLowerCase() !== reviewed.to.toLowerCase() ||
          parsed.value !== reviewed.value || BigInt(parsed.nonce) !== reviewed.nonce ||
          parsed.gasLimit !== reviewed.gasLimit || parsed.gasPrice !== reviewed.gasPrice) {
        throw new Error("The signed transaction did not match the reviewed Sepolia transfer.");
      }
      if (generation !== sessionGeneration || wallet !== activeWallet) {
        await bridge({ operation: "cancelAuthorization", ticket });
        return;
      }

      const response = await bridge({ operation: "broadcastTransaction", ticket, rawTransaction });
      ticket = null;
      pendingTransaction = null;
      el.reviewScreen.hidden = true;
      showToast("Sepolia transaction sent");
      setStatus(`Sent · ${response.transactionHash}`, "success");
      try {
        await updateBalance();
      } catch {
        setStatus("Transaction sent. Balance refresh failed; refresh before retrying.", "success");
      }
    } catch (error) {
      if (ticket) {
        bridge({ operation: "cancelAuthorization", ticket }).catch(() => {});
      }
      const message = error instanceof Error ? error.message : "Transaction failed.";
      if (generation === sessionGeneration) {
        el.reviewError.textContent = message;
        el.reviewError.hidden = false;
        setStatus(message, "error");
      }
    } finally {
      if (generation === sessionGeneration) setLoading(el.confirmButton, false);
    }
  }

  function closeOverlay() {
    bridge({ operation: "close" }).catch(() => {});
  }

  function installDrag() {
    const handle = document.querySelector("[data-drag-handle]");
    let drag = null;
    handle.addEventListener("pointerdown", (event) => {
      if (event.target.closest("button") || event.button !== 0) return;
      const rect = el.panel.getBoundingClientRect();
      drag = { pointerId: event.pointerId, startX: event.clientX, startY: event.clientY, left: rect.left, top: rect.top };
      handle.setPointerCapture(event.pointerId);
      event.preventDefault();
    });
    handle.addEventListener("pointermove", (event) => {
      if (!drag || event.pointerId !== drag.pointerId) return;
      const maxLeft = Math.max(8, window.innerWidth - el.panel.offsetWidth - 8);
      const maxTop = Math.max(8, window.innerHeight - el.panel.offsetHeight - 8);
      const left = Math.min(maxLeft, Math.max(8, drag.left + event.clientX - drag.startX));
      const top = Math.min(maxTop, Math.max(8, drag.top + event.clientY - drag.startY));
      el.panel.style.left = `${left}px`;
      el.panel.style.top = `${top}px`;
      el.panel.style.transform = "none";
    });
    const stopDrag = (event) => {
      if (drag && event.pointerId === drag.pointerId) drag = null;
    };
    handle.addEventListener("pointerup", stopDrag);
    handle.addEventListener("pointercancel", stopDrag);
    window.addEventListener("resize", () => {
      if (!el.panel.style.left || !el.panel.style.top) return;
      const maxLeft = Math.max(8, window.innerWidth - el.panel.offsetWidth - 8);
      const maxTop = Math.max(8, window.innerHeight - el.panel.offsetHeight - 8);
      el.panel.style.left = `${Math.min(maxLeft, Math.max(8, parseFloat(el.panel.style.left)))}px`;
      el.panel.style.top = `${Math.min(maxTop, Math.max(8, parseFloat(el.panel.style.top)))}px`;
    });
  }

  function initialize() {
    el.accountSelect.disabled = true;
    el.networkSelect.value = String(SEPOLIA_CHAIN_ID);
    setWalletControlsEnabled(false);
    el.networkSelect.addEventListener("change", () => {
      el.networkSelect.value = String(SEPOLIA_CHAIN_ID);
      setStatus("Sepolia is the only supported network.");
    });
    el.accountSelect.addEventListener("change", async () => {
      if (!mnemonic) return;
      try {
        deriveSelectedWallet();
        await updateBalance();
        setStatus("Account balance refreshed from Sepolia.", "success");
      } catch (error) {
        setStatus(error instanceof Error ? error.message : "Account switch failed.", "error");
      }
    });
    el.refreshButton.addEventListener("click", refreshBalance);
    el.copyButton.addEventListener("click", copyAddress);
    el.maxButton.addEventListener("click", fillMax);
    el.reviewButton.addEventListener("click", prepareReview);
    el.confirmButton.addEventListener("click", confirmTransaction);
    el.cancelReviewButton.addEventListener("click", cancelReview);
    el.cancelReviewTop.addEventListener("click", cancelReview);
    el.closeButton.addEventListener("click", closeOverlay);
    el.shade.addEventListener("click", closeOverlay);
    el.recipientInput.addEventListener("input", () => { el.reviewButton.disabled = !activeWallet; });
    el.amountInput.addEventListener("input", () => { el.reviewButton.disabled = !activeWallet; });
    installDrag();
    setStatus("Open the overlay to unlock the test wallet.");
  }

  window.unlockWallet = unlockWallet;
  window.lockWallet = lockWallet;
  document.addEventListener("DOMContentLoaded", initialize, { once: true });
})();
