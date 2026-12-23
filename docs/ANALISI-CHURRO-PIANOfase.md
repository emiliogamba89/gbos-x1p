# gbos-x1p — Analisi Project Churro e piano di implementazione

**Progetto:** installazione nativa di Googlebook OS (Android 17, recovery ARM64 `mica`) su Lenovo ThinkBook 16 G7 QOY (Snapdragon X Plus X1P-42-100)
**Data analisi:** 11 dicembre 2026
**Branch di lavoro:** `feature/uboot-dtbloader` (main intatto)
**Documento:** analysis + implementation checklist, pronto per essere tradotto in modifiche alla repo

---

## 1. Contesto e stato di partenza

### 1.1 Stato attuale di gbos-x1p

- Il kernel mica (Google GKI 6.12.81, ARM64) **avvia Android in QEMU con `-kernel` diretto** e raggiunge `sys.boot_completed=1`.
- Lo **stesso kernel fallisce nel percorso EFI stub**, anche in QEMU con DTB valida: è il blocco principale.
- La branch `feature/uboot-dtbloader` contiene una pipeline U-Boot/`booti` non ancora testata (U-Boot da compilare, test QEMU da eseguire).
- Recovery in uso: `mica 16560795` (Dell, X1E-80-100), diversa dalla `16471258` usata da gbos-vm.
- DTB specifica ThinkBook già predisposta nella repo; ramoops/pstore per la raccolta panic; correzioni alle regioni `no-map` Qualcomm.
- Obiettivo: USB avviabile con Googlebook OS, senza toccare l'SSD interno con Windows.

### 1.2 Stato dell'ecosistema (verifica web 11/12/2026)

**Nessuno ha ancora installato Googlebook OS nativamente su un laptop ARM Snapdragon non Google.** Tutti i progetti maturi sono x86:

| Progetto | Stato | Rilevanza per noi |
|---|---|---|
| [linuxkid473/gbos-x86 (gbOS86)](https://github.com/linuxkid473/gbos-x86) | Il più maturo: live USB + installer su SSD, rilevamento hardware al boot, 36 macchine testate, commit attivi (9/12/2026). Solo Intel x86 6a gen+ | Modello d'arrivo per "installer + hardware detection" |
| [alesimula/project-churro](https://github.com/alesimula/project-churro) | Converte la recovery ufficiale in immagine installabile per PC x86_64 UEFI generici; ultima attività 27/11/2026 | **Fonte primaria per le misure di sicurezza** (vedi §2) |
| [danbyumagic/gbrunch](https://github.com/danbyumagic/gbrunch) | Desktop raggiunto su HP Envy x360 (Intel); partizioni Google intatte + livello compatibilità su `/oem` | Architettura installazione, logging, download recovery con hash pinnati |
| [Mhsbrian/OpenBook](https://github.com/Mhsbrian/OpenBook) | Reimplementazione aperta da AOSP 17 + GKI, solo x86_64 | Riferimento lungo termine |
| [skylartaylor/gbos-vm](https://github.com/skylartaylor/gbos-vm) | ARM64 ma solo VM (Apple Silicon/QEMU) | Tecniche vendor EROFS, KeyMint/Gatekeeper software |

Conferme indipendenti che **GRUB + DTB esplicita funziona sul nostro stesso SoC (X1P-42-100, "Purwa")**:

1. [ereinha3/thinkbook-16-g7-qoy-fedora](https://github.com/ereinha3/thinkbook-16-g7-qoy-fedora) — il modello esatto del ThinkBook, boot via GRUB con `devicetree` esplicito, quasi tutto l'hardware funzionante.
2. [jglathe/linux_ms_dev_kit, discussion #56](https://github.com/jglathe/linux_ms_dev_kit/discussions/56) — HP OmniBook 5 16" OLED con lo stesso X1P-42-100: boot UEFI/GRUB + DTB custom, kernel 6.19.6; firmware Qualcomm da estrarre a mano da Windows.
3. [EndeavourOS forum](https://forum.endeavouros.com/t/eos-for-thinkbook-t16-g7-snapdragon-x-plus/70769) — ThinkBook T16 G7 con X1P-42-100; i grossi aggiornamenti SoC/DeviceTree board sono entrati nel kernel mainline 6.16.

Contesto: Qualcomm ha annunciato il supporto Linux ufficiale su Snapdragon X2 (Linux come terzo OS accanto a Windows e Googlebook) — l'ecosistema ARM sta convergendo nel mainline in fretta. **Il nostro progetto resterebbe il primo porting Googlebook nativo ARM.**

---

## 2. Analisi Project Churro: le misure di sicurezza

La scoperta più importante dell'analisi. L'immagine Googlebook presume di girare su un Googlebook e **aggiorna/rischia il firmware da sola, a ogni boot, senza chiedere**. Su un PC normale ogni una di queste componenti può danneggiare l'hardware o bloccare l'accesso a Windows. Churro le disabilita tutte nel feature pack `firmware-lockdown`, **senza interruttori per riattivarle**.

### 2.1 Le cinque minacce documentate da Churro

| # | Componente dell'immagine | Cosa fa su un Googlebook | Rischio su PC normale | Contromisure Churro |
|---|---|---|---|---|
| 1 | `spi-intel.writeable=1` in cmdline vendor + `flashrom`/`futility`/`vpd`/`crossystem`/`elogtool` | Riscrive coreboot, EC, VPD nella flash SPI | **BIOS brickato** | Flag rimosso, driver SPI blacklisted, tool rimossi |
| 2 | `fwupd` + `fwupd_blocking_update` (a ogni boot, `ApprovalRequired=false`, LVFS abilitato) | Aggiorna firmware touchscreen, camera, hub USB | Reflasha qualsiasi controller corrispondente: SSD, hub, dock, Thunderbolt | Rimosso completamente |
| 3 | `gscutil`, `check_tpm_clear` (a ogni boot, su `/dev/tpm0`) | Aggiorna/resetta il security chip Google | Invia comandi vendor/clear al **TPM del PC → BitLocker recovery, chiavi TPM perse** | Driver TPM blacklisted (i tool non trovano il TPM) |
| 4 | `efi_pstore` (integrato nel kernel GKI) | Salva il log kernel nelle variabili UEFI a ogni panic | **Riempie la NVRAM UEFI; alcuni firmware smettono di bootare** | `efi_pstore.pstore_disable=1` sempre in cmdline |
| 5 | fstab vendor `voldmanaged`: `/devices/*/nvme/nvme[1-9]*`, `/devices/*/mmc_host*`, `/devices/*/usb*` | SD/USB come storage | Android monta read-write o **offre di formattare** un secondo NVMe o l'eMMC interno con Windows. Già osservato: monta la propria chiavetta di log come "USB storage" | `firmware-lockdown` rimuove le righe `nvme` e `mmc_host` (resta `usb` per chiavette e dischi esterni) |

Regola di manutenzione di Churro, da copiare identica: **a ogni nuova immagine Googlebook ri-verificare gli script init di vendor e system** per nuovi updater:

```bash
grep -rE 'flashrom|futility|fwupd|gsc|tpm|crossystem' */etc/init
```

### 2.2 Extra emersi dal confronto con gbrunch (docs/06)

Questi punti erano errori o rischi reali trovati da Churro analizzando gbrunch — validi anche per noi:

1. **OTA updater:** `update_engine` / `update_verifier` vanno disabilitati. Con un account connesso l'immagine scaricherebbe GB di aggiornamento dentro userdata (e i snapshot Virtual A/B usano /data) per uno slot che il nostro bootloader non avvierà mai. gbrunch non li avvia affatto; Churro ha implementato `firmware-lockdown` su `update_engine`.
2. **Board tuning del vendor:** `init.ruby.rc` scrive i limiti RAPL del laptop Lenovo (PL1 18 W, PL2 35 W, PL4 150 W) e un TCC offset **su qualsiasi CPU su cui gira**: la macchina di test di Churro (CPU 55 W) girava fortemente throttled. Il loro `firmware-lockdown` rimuove quelle scritture da ogni file rc del vendor. → *Per noi: cercare nell'init del vendor mica gli rc specifici della board Dell e rimuovere le scritture di power/thermal.*
3. **Etichette SELinux:** modificare `/vendor/build.prop` con `sed -i` su un host senza SELinux **perde gli xattr** e l'immagine ricostruita esce senza label. I loro script ora modificano in place e verificano la label. → *Regola per tutti i nostri script di repack EROFS.*

### 2.3 Idee di gbrunch dichiarate "worth reusing" da Churro (valide anche per noi)

| Idea | Effort | Note |
|---|---|---|
| fstab override senza `voldmanaged` nvme/mmc | piccolo | punti sicurezza §2.1 n.5 |
| Disabilitare `update_engine` + `update_verifier` | piccolo | |
| `regulatory.db` + firma upstream (wireless-regdb) | piccolo | evita "regulatory.db is malformed or signature is missing" e sblocca i canali |
| Inventario hardware nel log di boot | piccolo | modali PCI/USB/ACPI + driver bound: esattamente ciò che serve per aggiungere driver su laptop sconosciuti |
| Log di boot precoci: kmsg + logcat dal primo secondo, file a dimensione fissa crash-safe leggibili da Windows | piccolo-medio | gbrunch aveva log FAT che finivano vuoti; i file a dimensione fissa risolvono |
| Download automatico recovery dal catalogo Google con hash pinnati | piccolo | il catalogo `production_recovery.json` elenca però solo recovery x86 (ruby, lapis, moonstone): la nostra `mica` resta da gestire a parte |
| Installer con guardie GPT (backup/readback/rollback, mai rimpicciolire NTFS, append a BootOrder) | medio | per quando installeremo su disco con Windows |

### 2.4 Confronto Churro vs gbOS86 (docs/08) — insegnamenti architetturali

| Aspetto | gbOS86 | Churro | Lezione per gbos-x1p |
|---|---|---|---|
| Kernel | build propria android17-6.18 con config laptop | GKI Google ricompilato **bit-compatibile** (4501 CRC identici, kABI check 0) così i moduli Google continuano a caricare | Su ARM: il nostro kernel mica resta il riferimento; aggiunte driver solo con kABI intatto, oppure valutare kernel 6.18+ come gbOS86 |
| Boot | EFI stub → busybox stage0 nel kernel → loop mount da super.img → switch root (salta first-stage init) | GRUB → kernel + initrd → **first-stage init Android vero** con fstab reale e `boot_part_uuid` | Il nostro obiettivo è il percorso Android nativo (first-stage init), non lo switch-root |
| Safety | SELinux **permissive** | SELinux enforcing + lockdown completo | Teniamo enforcing e il lockdown |
| HW detection | `hwdetect.txt` a ogni boot (DMI, device senza driver, firmware mancante) | no | Copiamo l'idea di gbOS86: inventario hardware nel log |
| Install | menu live/install/boot-installed, conferma con numero di serie del disco, update che conserva i dati | `churro.sh install`, intero disco | Il numero di serie come conferma di formattazione è un'ottima guardia anti-cancellazione |

---

## 3. Applicazione al caso ThinkBook (ARM, recovery mica)

Il mapping delle contromisure di Churro sul nostro stack ARM. Le sezioni CPU/x86 di Churro (emulazione `#UD` AVX, `crypto-generic` per `-march=pantherlake`, i915/xe, VMD) **non si applicano**: l'utensileria ARM64 non ha il problema del floor di istruzioni e la nostra GPU è Adreno. Il resto si applica quasi tutto.

| Minaccia Churro | Si applica a mica/ThinkBook? | Azione concreta |
|---|---|---|
| `spi-intel.writeable=1` | No come flag Intel; **ma verificare la cmdline del vendor mica** per flag analoghi (flash write, `qcom,` flash) e rimuoverli | Grep nella cmdline vendor + blacklist dei driver flash se presenti |
| `fwupd` + `fwupd_blocking_update` | Sì, è componentistica generica dell'immagine | Rimuovere dal vendor/initramfs; verificare assenza di chiamate in init rc |
| `gscutil` / `check_tpm_clear` su `/dev/tpm0` | **Sì, critico.** Il ThinkBook ha un TPM e la partizione Windows ha BitLocker: un clear TPM = perdita chiavi | Blacklist dei driver TPM nel kernel/initramfs (es. `tpm_crb`, `tpm_tis_spi`, e i driver GSC Google se compilati) durante il boot Android; rimuovere/disabilitare `gscutil`, `check_tpm_clear` e i servizi che li invocano |
| `efi_pstore` | **Sì, critico.** Il kernel GKI 6.12 lo integra | `efi_pstore.pstore_disable=1` in cmdline **in ogni voce di boot** (GRUB e U-Boot). Nota: il nostro ramoops/pstore per i panic resta valido — è il backend RAM, non quello EFI |
| fstab `voldmanaged` nvme/mmc | **Sì, critico.** Il ThinkBook ha un solo NVMe con Windows dentro | Rimuovere da fstab vendor le righe `/devices/*/nvme/*` e `/devices/*/mmc_host*`; tenere `usb`. Il disco interno non deve mai essere auto-montato |
| OTA updater | Sì | Disabilitare `update_engine` / `update_verifier` / servizi OTA nel vendor |
| Board tuning Dell | Sì (analogo a init.ruby.rc) | Individuare gli rc specifici della board nel vendor mica; rimuovere scritture power/thermal e registrazioni specifiche del modello Dell |
| SELinux label in repack | Sì | Tutti gli script EROFS devono modificare in place e preservare gli xattr; aggiungere verifica della label nel build |
| `display-density` (Churro) | Sì | La density fissa del vendor mica (pannello Dell) va sostituita con una impostata al boot dal pannello reale (1920x1200 del ThinkBook) |
| `setup-no-ota` + software KeyMint/Gatekeeper (Churro/gbos-vm) | Sì | Già nel piano vendor: AOSP software KeyMint + Gatekeeper non-secure al posto dei HAL Trusty/GSC |

---

## 4. Piano di boot: GRUB + DTB esplicita (metodo Fedora) come via primaria

### 4.1 Perché questo percorso è adesso la priorità

Il progetto Fedora sul **nostro identico modello** ha incontrato esattamente il nostro sintomo — la macchina si riavvia appena GRUB passa il controllo al kernel — e l'ha risolto così:

- Il kernel Fedora contiene DTB embedded (`.dtbauto`) con una tabella `.hwids` che mappa i CHID (hardware ID da SMBIOS) ai target; **i CHID del ThinkBook non sono nella tabella** → la macchina si resetta.
- Soluzione: `boot/custom.cfg` passa a GRUB la DTB esplicitamente. GRUB **la installa nella EFI configuration table prima di `StartImage()`**; lo stub del kernel trova la DTB lì e salta completamente il CHID matching.

Rilevanza per noi: il nostro kernel mica muore nell'EFI stub. È plausibile che la causa sia la stessa famiglia di problemi (DTB errata/assente nella config table quando il kernel arriva via EFI stub). Il metodo GRUB `devicetree` consegna la DTB esatta nella EFI configuration table **prima** che lo stub parta — replicabile con il kernel mica senza toccarlo. Va verificato prima del piano U-Boot (che resta piano B, non lo eliminiamo).

### 4.2 Requisiti e dettagli del metodo

1. **Secure Boot OFF nel firmware Lenovo. Non negoziabile:** sotto lockdown GRUB disabilita il comando `devicetree`.
2. Struttura GRUB:
   - `custom.cfg` viene caricato da `grub.cfg` e **non** viene rigenerato da `grub2-mkconfig` — è il posto giusto per le voci sperimentali.
   - Voce di boot tipo:
     ```grub
     menuentry "Googlebook OS (mica) — probe" {
         search --set=root --label BOOTPART
         linux /boot/kernel.Image <cmdline>
         initrd /boot/initrd.img
         devicetree /boot/dtb/x1p42100-lenovo-thinkbook-16.dtb
     }
     ```
3. **Cmdline** (file `kernel-cmdline` dedicato, non dentro `grub.cfg`):
   - `efi_pstore.pstore_disable=1` (safety §2.1 n.4 — sempre presente);
   - i parametri Android necessari (`androidboot.boot_part_uuid`, ecc.) coerenti col layout GPT della USB;
   - per il debug video: `earlycon=efifb` — attenzione: **`earlycon` nudo è inutile** perché punta a una porta seriale che questo laptop non ha (lezione dal repo Fedora).
4. **DTB:** per il primo probe usare la DTB Lenovo originale (`qcom/x1p42100-lenovo-thinkbook-16.dtb`, quella già riconosciuta da dtbloader per il nostro modello esatto), **senza** modifiche sperimentali alle regioni `no-map`.
5. `/boot/dtb` va ripuntato al kernel/dtb giusto a ogni aggiornamento (lezione Fedora).

### 4.3 Validazione in QEMU prima dell'hardware

Prima di scrivere nulla su chiavetta: replicare in QEMU il percorso GRUB → `devicetree` → kernel mica, per verificare che la DTB consegnata via EFI configuration table sblocchi l'EFI stub. Questo testa l'ipotesi a costo zero e dà un ambiente di confronto col percorso `-kernel` già funzionante. Il branch `feature/uboot-dtbloader` resta disponibile: se GRUB `devicetree` non sblocca lo stub, `booti` di U-Boot è il fallback naturale.

---

## 5. Checklist di implementazione per gbos-x1p

Ogni fase ha criteri di verifica misurabili. Nessuna fase tocca l'SSD interno.

### Fase 0 — Safety lockdown (PRIORITÀ ASSOLUTA, prima di qualsiasi boot reale)

> L'immagine Googlebook assume di essere su un Googlebook. Finché questa fase non è completata e verificata, **nessun test su hardware reale**.

- [ ] **0.1** Rimuovere dal vendor/initramfs: `fwupd`, `fwupd_blocking_update`, `update_engine`, `update_verifier` e i relativi init rc.
- [ ] **0.2** Rimuovere/disabilitare `gscutil`, `check_tpm_clear` e ogni servizio che scrive su `/dev/tpm0`; blacklistare i driver TPM nel kernel/initramfs del boot Android (verificare quali sono compilati nel GKI mica: `tpm_crb`, `tpm_tis*`, driver GSC).
- [ ] **0.3** Verificare e ripulire la cmdline vendor (come Churro fa con `spi-intel.writeable=1`): grep di `writeable`, `flashrom`, `futility`, `vpd`, `crossystem`, `elogtool` in cmdline e init rc.
- [ ] **0.4** fstab vendor: rimuovere le righe `voldmanaged` con `/devices/*/nvme/*` e `/devices/*/mmc_host*`; conservare `usb`. Verifica: nessuna riga nvme/mmc nel fstab finale.
- [ ] **0.5** `efi_pstore.pstore_disable=1` in ogni voce di boot (GRUB custom.cfg e futuro U-Boot env). Verifica: presente in cmdline effettiva a boot avvenuto (`/proc/cmdline`).
- [ ] **0.6** Individuare gli init rc specifici della board Dell nel vendor mica (analogo a `init.ruby.rc` di Churro) e rimuovere le scritture power/thermal specifiche del modello.
- [ ] **0.7** Verificare gli script di repack EROFS: modifiche in place, xattr/SELinux label preservate; aggiungere check automatico della label post-build.
- [ ] **0.8** Grep di manutenzione da rieseguire a ogni nuova recovery:
      `grep -rE 'flashrom|futility|fwupd|gsc|tpm|crossystem' */etc/init`
- [ ] **0.9** Logging crash-safe all'interno dell'initramfs: kmsg + logcat dal primo secondo, file a dimensione fissa su partizione FAT leggibile da Windows (modello Churro `debug-log`); evitare i log a crescita libera su FAT che finivano vuoti in gbrunch.

### Fase 1 — Boot probe GRUB + DTB (in QEMU, poi hardware)

- [ ] **1.1** Script QEMU: GRUB ARM64 con `custom.cfg` + comando `devicetree` che consegna la DTB Lenovo originale nella EFI configuration table, poi avvii il kernel mica (riproduzione del percorso EFI stub).
- [ ] **1.2** Criterio QEMU: il kernel mica supera il punto in cui prima moriva nell'EFI stub e arriva a init (confronto con il percorso `-kernel` di riferimento già funzionante).
- [ ] **1.3** Preparare la USB di probe (solo USB esterna): GRUB ARM64, kernel mica, initrd probe, DTB Lenovo originale, partizione FAT per i log. Secure Boot OFF documentato nella procedura.
- [ ] **1.4** Test su ThinkBook da USB: obiettivo kernel che avvia e log completo su FAT.
- [ ] **1.5** Se 1.4 fallisce: attivare il piano B U-Boot/`booti` già predisposto nella branch `feature/uboot-dtbloader` (test QEMU prima, come da `docs/UBOOT-BOOT-PROBE.md`).
- [ ] **1.6** In tutti i casi: raccogliere l'inventario hardware nel log (modali PCI/USB/ACPI + driver bound + `hwdetect` stile gbOS86: device senza driver, firmware mancante).

### Fase 2 — Firmware e driver per X1P-42-100

- [ ] **2.1** Estrarre i firmware Qualcomm dalla partizione Windows del ThinkBook (metodo documentato da jglathe per l'OmniBook 5, stesso SoC: gli estrattori automatici non riconoscono la macchina, i blob vanno presi a mano). Liste attese: Wi-Fi (WCN7850), BT, GPU Adreno, audio, USB-PD.
- [ ] **2.2** Aggiungere `regulatory.db` + `.p7s` upstream (wireless-regdb) al firmware pack.
- [ ] **2.3** Confrontare la DTB Lenovo (kernel 6.12 mica) con i DTS mainline recenti per x1p42100: il supporto board è entrato nel mainline dal 6.16 in poi — raccogliere le differenze per GPU, PCIe, Wi-Fi, NVMe, USB, IOMMU.
- [ ] **2.4** Driver aggiuntivi solo con kABI del kernel mica intatto (modello Churro: kABI check 0/4501) oppure valutazione kernel 6.18+ come gbOS86 (decisione da prendere dopo 1.4).
- [ ] **2.5** Feature pack stile Churro: `firmware-extra` guidato dai modinfo dei moduli (lista automatica, non manuale), `drivers-extra` con check ABI.
- [ ] **2.6** Valutare l'aggiornamento alla recovery mica più recente (`17.CL3B.260622.301.R2`, cfr. §6.2) **solo dopo Fase 0 completata**: sulla nuova immagine rieseguire il grep 0.8, ri-verificare fstab/cmdline/updater e tutti gli script di repack (offset e simboli possono cambiare tra build).

### Fase 3 — Vendor mica adattato al ThinkBook

- [ ] **3.1** Software KeyMint (AOSP) + Gatekeeper non-secure al posto dei HAL Trusty/GSC (tecniche gbos-vm aggiornate alla recovery `16560795` — attenzione a non copiare offset/dimensioni dalla `16471258`).
- [ ] **3.2** `display-density`: density dal pannello reale (1920x1200) invece della fissa del vendor.
- [ ] **3.3** Ricostruzione vendor EROFS con label SELinux preservate (vedi 0.7).
- [ ] **3.4** GPU Adreno X1-45: il vendor mica è costruito per X1-85 (Dell). Valutare se lo stack funziona con il nodo GPU della DTB Lenovo + firmware estratti; questa è la principale incognita per il desktop accelerato. Fallback: framebuffer semplice (simpledrm) per arrivare comunque alla UI senza accelerazione.
- [ ] **3.5** Audio: l'audio Qualcomm del ThinkBook (topology + UCM) è improbabile funzioni al primo colpo (il progetto Fedora usa script dedicati per speaker e microfono). Marcare come limitazione nota; puntare prima a video/Wi-Fi/USB.
- [ ] **3.6** Confronto con il secondo vendor ARM: la recovery `quartz` HP (X1E-80-100, stessa board Bluey della mica — cfr. §6.1) serve da confronto per separare le componenti generiche Snapdragon X da quelle board-specifiche Dell (HAL Adreno, audio, credential services).

### Fase 4 — USB completa e installazione esterna

- [ ] **4.1** USB completa: GRUB, kernel mica, DTB, initramfs, super (system/vendor intatti da recovery con verity gestita come da piano), userdata su supporto esterno.
- [ ] **4.2** Obiettivo: schermata di setup e launcher sul ThinkBook, log completo disponibile.
- [ ] **4.3** Solo dopo un desktop stabile: valutare l'installer su SSD esterno, con le guardie di gbOS86 (conferma col numero di serie del disco) e di Churro (mai rimpicciolire NTFS, append a BootOrder, backup GPT/readback/rollback).
- [ ] **4.4** Dual boot interno: ultima fase, separata, con piano di rollback.
- [ ] **4.5** Adottare il pattern di `googlebook_image_rebuilder` (cfr. §6.3): profili per dispositivo, firma AVB con chiave locale conservata e versionata (`vbmeta.pem`), percorso di aggiornamento che conserva i dati e richiede la stessa chiave.

---

## 6. Aggiornamenti e verifiche del 21 dicembre 2026

Secondo giro di verifica web e risultati concreti. **Conferma: nessun progetto di Googlebook OS nativo su laptop ARM Snapdragon non Google esiste ancora** — il campo resta libero.

### 6.1 Verifica del SoC dell'HP Googlebook "quartz"

L'HP Googlebook 14 / 14c (codename **quartz**) monta **Snapdragon X Elite X1E-80-100** (12 core), confermato da benchmark su dispositivi reali ([DevCheck](https://devcheck.app/devices/hp/quartz): "Snapdragon X Elite - X1E80100"), da [Notebookcheck](https://www.notebookcheck.net/HP-Googlebook-14c-Reviews-and-Specs.1477422.0.html) (14c: X1E-80-100) e da [GbookHub](https://gbookhub.io/articles/hp-googlebook-14c-energy-star). Entrambi i Googlebook ARM ufficiali (mica Dell e quartz HP) derivano dalla stessa board di riferimento Qualcomm Snapdragon X (**"Bluey"**).

**Conseguenze per il progetto:**

1. **Mica resta la nostra base**: quartz non è più vicino al nostro X1P-42-100 — è lo stesso X1E-80-100 della mica. Nessun cambio di recovery consigliato per motivi di SoC.
2. **Quartz come secondo vendor di confronto (Fase 3.6)**: avere due vendor ARM (Dell e HP) sulla stessa piattaforma Bluey permette di separare le componenti generiche Snapdragon X da quelle specifiche della singola board — utile per HAL grafica Adreno, audio e credential services.
3. **Da monitorare**: secondo leak (WindowsReport) Googlebook con Snapdragon X Plus 8-core a 3,4 GHz (classe **X1P-42-100**, il nostro SoC) sarebbe in pipeline; [GbookHub](https://gbookhub.io/articles/googlebook-development-boards-models-overview) traccia nuove board Snapdragon X ("Aneto", "Meru" derivata da Quartz). Quando esce una recovery ARM per un modello X1P, diventa il miglior punto di partenza possibile.

### 6.2 Versioni delle recovery ufficiali

[cros.tech/googlebooks](https://cros.tech/googlebooks) elenca 5 modelli (moonstone/Acer, lapis/ASUS, mica/Dell, quartz/HP, ruby/Lenovo), tutti alla build **17.CL3B.260622.301.R2** — più recente della `16560795` nel nostro PLAN (e gbos-vm usa addirittura la `16471258`).

- **Valutare l'aggiornamento alla build mica più recente solo dopo la Fase 0** (vedi 2.6): una nuova immagine richiede il re-check completo delle minacce (regola Churro, punto 0.8) e la ri-verifica di tutti gli script di repack.
- Le recovery x86 hanno un catalogo pubblico (`production_recovery.json`) con hash; per le ARM (mica/quartz) la fonte/verifica va gestita a parte.

### 6.3 Novità dall'ecosistema

| Novità | Rilevanza |
|---|---|
| [Tentativo nativo ARM su tablet (r/Googlebook)](https://www.reddit.com/r/Googlebook/comments/1yktha7/trying_to_run_googlebook_os_on_a_snapdragon_680): mica/quartz su Snapdragon 680 → **muro ARMv8.0/LSE** | Le immagini Googlebook ARM richiedono istruzioni LSE (ARMv8.1+). Il nostro X1P le supporta → nessun impatto. Conferma che i tentativi nativi ARM sono appena iniziati e nessuno ha ancora bootato |
| [merckhung/googlebook_image_rebuilder](https://github.com/merckhung/googlebook_image_rebuilder) (25/10/2026, x86): profili per dispositivo, firmware pinnato, **firma AVB con chiave locale**, installazione su storage interno **e aggiornamenti successivi** con la stessa chiave, boot UEFI nativo testato su 3 macchine | Il pattern più completo per la nostra Fase 4 (installer + updates). Basato su gbOS86 e "Googlebook-anywhere" |
| [Articolo Silicon Report su gbos-vm "Arm-on-Arm"](https://www.thesiliconreport.com/articles/booting-android-17-googlebook-os-on-apple-silicon-inside-the-gbos-vm-arm-on-arm) | Conferma: gbos-vm resta VM-only (Hypervisor.framework su Apple Silicon), nessun boot nativo |
| [gbookhub.io](https://gbookhub.io) — monitoraggio modelli/board Googlebook | Fonte per intercettare nuove board/recovery Snapdragon X (in particolare modelli X1P) |

---

## 7. Rischi aperti

| Rischio | Impatto | Mitigazione |
|---|---|---|
| GPU Adreno X1-45 vs vendor costruito per X1-85 | Nessuna accelerazione grafica | Nodo GPU della DTB Lenovo + firmware estratti; fallback simpledrm per la UI |
| Recovery `16560795` vs `16471258` (gbos-vm) | Script di repack non portabili alla cieca | Tutti gli offset/da verificare sulla nostra recovery |
| Kernel mica 6.12.81 vs mainline che avanza (6.16+ ha i board update per x1p42100) | DTB e driver potenzialmente datati per il nostro SoC | Fase 2.3: confronto sistematico; decisione kernel dopo il boot probe |
| EFI stub potrebbe non essere solo un problema di DTB | Il metodo GRUB non sblocca | Piano B U-Boot/`booti` già predisposto |
| Firmware Qualcomm non estraibile automaticamente | Wi-Fi/BT/audio fermi | Procedura manuale da Windows (jglathe), inventario hardware per sapere cosa manca |
| TPM/BitLocker (Windows interno) | Perdita chiavi se TPM toccato | Fase 0.2 completa prima di ogni test reale |
| NVRAM UEFI riempita da efi_pstore | Firmware che non boot più | Fase 0.5, cmdline sempre presente |

---

## 8. Fonti

- Project Churro: [README](https://github.com/alesimula/project-churro/blob/main/README.md) · [05-hardware-support.md](https://github.com/alesimula/project-churro/blob/main/docs/05-hardware-support.md) · [06-gbrunch-comparison.md](https://github.com/alesimula/project-churro/blob/main/docs/06-gbrunch-comparison.md) · [08-gbos86-comparison.md](https://github.com/alesimula/project-churro/blob/main/docs/08-gbos86-comparison.md)
- gbOS86: [repo](https://github.com/linuxkid473/gbos-x86) · [gbos86.com](https://gbos86.com)
- gbrunch: [repo](https://github.com/danbyumagic/gbrunch)
- Fedora su ThinkBook 16 G7 QOY: [ereinha3/thinkbook-16-g7-qoy-fedora](https://github.com/ereinha3/thinkbook-16-g7-qoy-fedora)
- HP OmniBook 5 (X1P-42-100): [jglathe/linux_ms_dev_kit discussion #56](https://github.com/jglathe/linux_ms_dev_kit/discussions/56)
- EndeavourOS su ThinkBook T16 G7 (X1P-42-100): [forum thread](https://forum.endeavouros.com/t/eos-for-thinkbook-t16-g7-snapdragon-x-plus/70769)
- gbos-vm: [skylartaylor/gbos-vm](https://github.com/skylartaylor/gbos-vm)
- dtbloader (riconosce il ThinkBook 16 G7 QOY, carica `qcom/x1p42100-lenovo-thinkbook-16.dtb`): [TravMurav/dtbloader](https://github.com/TravMurav/dtbloader)
- Catalogo recovery ufficiali: [cros.tech/googlebooks](https://cros.tech/googlebooks)
- HP Googlebook "quartz" (SoC X1E-80-100): [DevCheck](https://devcheck.app/devices/hp/quartz) · [Notebookcheck 14c](https://www.notebookcheck.net/HP-Googlebook-14c-Reviews-and-Specs.1477422.0.html) · [GbookHub](https://gbookhub.io/articles/hp-googlebook-14c-energy-star)
- Board di sviluppo Googlebook Snapdragon X: [GbookHub overview](https://gbookhub.io/articles/googlebook-development-boards-models-overview)
- googlebook_image_rebuilder: [merckhung/googlebook_image_rebuilder](https://github.com/merckhung/googlebook_image_rebuilder)
- Tentativo nativo ARM (muro LSE): [r/Googlebook thread](https://www.reddit.com/r/Googlebook/comments/1yktha7/trying_to_run_googlebook_os_on_a_snapdragon_680)
- gbos-vm "Arm-on-Arm" (VM-only): [Silicon Report](https://www.thesiliconreport.com/articles/booting-android-17-googlebook-os-on-apple-silicon-inside-the-gbos-vm-arm-on-arm)
