# Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC Architecture)

> [!IMPORTANT]
> **POC vs. Production Compliance Disclaimer**
> This Proof of Concept (POC) demonstrates production-inspired technical controls (WORM immutability, Managed Identity, private/least-privilege RBAC, audit logging, and automated lifecycle tiering). **Deploying this POC does not by itself grant HIPAA certification.** Production HIPAA/HL7 FHIR workloads require a signed Microsoft Business Associate Agreement (BAA), Private Endpoints / VNet integration, Customer-Managed Keys (CMK) in Azure Key Vault, Microsoft Defender for Storage, organizational governance, and formal compliance audits.
> **Always use synthetic, non-PHI DICOM files in this POC.**

---

## 1. End-to-End Architecture Overview

### Mermaid Architecture Diagram

```mermaid
flowchart TB
    subgraph Client["Clinician / PACS / Synthetic Upload"]
        UP["Synthetic DICOM Upload<br/>(upload_sample.py / PACS Sim)"]
        REHYD_REQ["Rehydration Request<br/>(HTTP / Event Grid)"]
    end

    subgraph Security["Governance & Identity"]
        UAMI["User-Assigned Managed Identity<br/>(Zero Hardcoded Secrets)"]
        POL["Azure Policy<br/>(Storage Compliance Guardrails)"]
    end

    subgraph Storage["Azure Storage Account (ADLS Gen2 + RA-GRS)"]
        direction TB
        RAW["raw-imaging<br/>(Hot Tier -> Ingestion)"]
        HOT["hot-archive<br/>(0-6m Hot -> 6-18m Cool -> 18m-7y Cold -> Delete)"]
        COLD["cold-archive<br/>(Container WORM: 7-Year Time-Based Retention)"]
        HOLD["compliance-hold<br/>(Container WORM + Legal Hold Tags)"]
        DEMO["archive-demo<br/>(Isolated Archive Rehydration Demo - No Production LCM)"]
        TBL["Azure Table Storage<br/>(RehydrationWorkflowStatus & Audit)"]
        LCM["Blob Lifecycle Management<br/>(Hot -> Cool -> Cold -> Delete)"]
    end

    subgraph Eventing["Event-Driven Pipeline"]
        EG["Azure Event Grid<br/>(BlobCreated, TierChanged, Rehydrate)"]
    end

    subgraph Compute["Azure Functions (Python 3.11 + pydicom)"]
        FN_HOST["Function Host Storage<br/>(Dedicated Standard_LRS)"]
        FN_DICOM["DICOM Metadata Function<br/>(Extract Non-PHI Tags -> Metadata & Cosmos DB)"]
        FN_REHYD["Rehydration Function<br/>(RBAC Check -> Cold Direct / Archive Rehydrate -> Table)"]
    end

    subgraph Data["Metadata Catalogue"]
        COSMOS["Azure Cosmos DB (NoSQL Serverless)<br/>(DICOM Metadata JSON Catalogue)"]
    end

    subgraph Notify["Notifications"]
        LA["Azure Logic Apps<br/>(Email / Microsoft Teams Alerts)"]
    end

    subgraph Observe["Monitoring & DR"]
        LAW["Log Analytics Workspace"]
        MON["Azure Monitor + Alerts + Workbook"]
        DR["Secondary Paired Region (RA-GRS)<br/>(-secondary Read-Only Endpoint)"]
    end

    UP --> RAW
    RAW -->|BlobCreated Event| EG
    EG -->|Trigger| FN_DICOM
    FN_DICOM -->|Read DICOM via UAMI| RAW
    FN_DICOM -->|Set x-ms-meta-* Lifecycle Metadata| RAW
    FN_DICOM -->|Insert JSON Doc via UAMI| COSMOS

    REHYD_REQ --> FN_REHYD
    FN_REHYD -->|Check Tier & Access via UAMI| Storage
    FN_REHYD -->|Write Status| TBL
    FN_REHYD -->|Trigger Notification| LA

    LCM -.->|Automatic Tiering & Expiry| HOT
    LCM -.->|Automatic Tiering & Expiry| COLD
    Storage -->|Async Geo-Replication| DR
    Storage -->|Diagnostics & Metrics| LAW
    FN_DICOM -->|Logs| LAW
    FN_REHYD -->|Logs| LAW
    LAW --> MON
    UAMI -.->|Authenticates| FN_DICOM
    UAMI -.->|Authenticates| FN_REHYD
    POL -.->|Evaluates| Storage
```

---

## 2. Critical Azure Compatibility & Design Decisions

As verified against Azure Storage platform rules:

1. **ADLS Gen2 (`is_hns_enabled = true`) + Container-Level WORM vs. Version-Level WORM:**
   - Azure Storage accounts with Hierarchical Namespace (HNS / ADLS Gen2) **support Container-Level WORM** (time-based retention policies + container-level Legal Hold tags).
   - **Version-Level WORM** (`immutableStorageWithVersioning`) is **not supported** when HNS is enabled because Blob Versioning cannot coexist with HNS.
   - Therefore, this POC uses **Container-Level WORM** (`azurerm_storage_container_immutability_policy` / ARM container immutability & legal hold APIs) on the HNS-enabled ADLS Gen2 account.

2. **ADLS Gen2 (`is_hns_enabled = true`) + Blob Metadata vs. Blob Index Tags:**
   - Standard **Blob Index Tags** (`x-ms-tags`) are not natively supported with Lifecycle Management on HNS-enabled accounts.
   - Therefore, the DICOM pipeline writes **Blob Metadata (`x-ms-meta-*`)** (e.g., `acquisition_date`, `study_date`, `modality`, `lifecycle_tier_target`) on the ADLS Gen2 blobs AND stores the full searchable JSON document in **Azure Cosmos DB**.
   - **Important:** Ordinary blob metadata (`x-ms-meta-*`) **never** enforces legal holds. Actual immutability and litigation hold enforcement is strictly implemented via **Azure WORM Time-Based Retention** and **Azure Legal Hold tags** at the container immutability policy layer.

3. **Why Archive Tier Is Excluded from Production Lifecycle:**
   - The business SLA requires medical image retrieval within **1 hour**.
   - Azure **Archive tier** is an *offline* tier where Standard rehydration takes up to **15 hours** (and High priority can still take up to ~1 hour for objects under 10 GB, with significantly higher per-GB retrieval fees and a 180-day minimum retention penalty).
   - Azure **Cold tier** is an *online* tier providing immediate/millisecond-to-seconds first-byte access with zero rehydration wait time, satisfying the 1-hour SLA while still delivering substantial storage savings over Hot/Cool.
   - Archive rehydration is demonstrated strictly in an isolated `archive-demo` container excluded from the production lifecycle policy.

4. **Dedicated Storage Account for Azure Functions Host:**
   - Azure Functions requires `AzureWebJobsStorage` for internal host locks, checkpoints, and triggers.
   - Using the WORM/HNS imaging account for `AzureWebJobsStorage` would cause conflicts with immutability and lifecycle rules. Thus, the Function App uses a dedicated lightweight `Standard_LRS` host storage account and connects to the medical imaging account via **User-Assigned Managed Identity**.

5. **Metadata Catalogue Choice (Cosmos DB NoSQL Serverless):**
   - Selected **Azure Cosmos DB (NoSQL Serverless)** because it stores native JSON DICOM metadata documents (aligned with DICOMweb/HL7 FHIR JSON structures), scales to near-zero cost when idle (~$1.25/mo minimum 5 GB storage in Serverless, or $0 if subscription Free Tier is available), and supports passwordless **Managed Identity RBAC** (`Cosmos DB Built-in Data Contributor`).

---

## 3. Bilingual Resource Inventory (Simple English + Hindi)

| # | Azure Resource | Purpose (English) | आसान हिंदी में समझ (Simple Hindi) |
|---|---|---|---|
| 1 | **Resource Group** (`azurerm_resource_group`) | Logical container holding all POC resources in Region A. | एक फ़ोल्डर जैसा कंटेनर जो इस प्रोजेक्ट के सभी Azure संसाधनों को एक जगह रखता है। |
| 2 | **Imaging Storage Account** (`ADLS Gen2 + RA-GRS`) | Main 5PB-scale medical imaging store with Hierarchical Namespace (HNS) and Read-Access Geo-Redundancy. | मुख्य स्टोरेज जहाँ DICOM मेडिकल इमेज रखी जाती हैं; इसमें फ़ोल्डर स्ट्रक्चर (ADLS Gen2) और दूसरे रीजन में बैकअप (RA-GRS) होता है। |
| 3 | **Blob Containers** (`raw-imaging`, `hot-archive`, `cold-archive`, `compliance-hold`, `rehydration-test`, `archive-demo`) | Separate private containers for ingestion, lifecycle tiering, WORM retention, legal holds, rehydration testing, and isolated archive demo. | अलग-अलग निजी कंटेनर: नई फ़ाइलों के लिए (`raw-imaging`), टियरिंग के लिए (`hot-archive`, `cold-archive`), 7-साल WORM व Legal Hold (`compliance-hold`), रीहाइड्रेशन टेस्ट (`rehydration-test`) और Archive डेमो (`archive-demo`)। |
| 4 | **Blob Lifecycle Management** | Automated rules moving blobs: Hot (0-6m) -> Cool (6-18m) -> Cold (18m-7y) -> Delete (>7y). | अपने-आप चलने वाले नियम जो पुरानी इमेज को सस्ते स्टोरेज टियर (Cool/Cold) में ले जाते हैं और 7 साल बाद डिलीट करते हैं। |
| 5 | **WORM & Legal Hold** | Time-based retention (2555 days = 7 yrs) + Legal Hold tags preventing deletion/modification even by admins. | ऐसा सुरक्षा ताला (WORM) जिससे 7 साल तक कोई एडमिन भी फ़ाइल को बदल या मिटा नहीं सकता; Legal Hold केस खत्म होने तक डिलीशन रोकता है। |
| 6 | **Azure Table Storage** | Lightweight NoSQL key-value table tracking rehydration workflow requests and audit statuses. | एक हल्की टेबल जो रीहाइड्रेशन रिक्वेस्ट का स्टेटस (Pending, InProgress, Completed, Failed) रिकॉर्ड करती है। |
| 7 | **Function Host Storage** (`Standard_LRS`) | Dedicated storage account required by Azure Functions runtime internals. | Azure Function को चलाने के लिए उसकी अपनी अलग छोटी स्टोरेज (मेडिकल डेटा से अलग)। |
| 8 | **User-Assigned Managed Identity** | Passwordless identity allowing Functions to access Storage, Tables, and Cosmos DB via RBAC. | बिना पासवर्ड या की (Secret) के सुरक्षित पहचान, जिससे Function अन्य Azure सेवाओं से जुड़ता है। |
| 9 | **Azure Function App (Python 3.11)** | Serverless Python compute running `pydicom` metadata extraction and rehydration orchestration. | सर्वरलेस Python कोड जो DICOM फ़ाइल अपलोड होते ही उसका मेटाडेटा पढ़ता है और रीहाइड्रेशन संभालता है। |
| 10 | **Azure Event Grid** | Event router delivering `BlobCreated` and storage events to Azure Functions in real time. | इवेंट राउटर जो स्टोरेज में नई फ़ाइल आते ही तुरंत Function को सूचना भेजता है। |
| 11 | **Azure Cosmos DB (Serverless)** | JSON metadata catalogue storing non-PHI DICOM identifiers (`StudyInstanceUID`, `Modality`, `StudyDate`). | एक NoSQL डेटाबेस जो हर DICOM इमेज की JSON जानकारी (जैसे Modality, StudyDate) सेव करता है। |
| 12 | **Azure Logic Apps** | Low-code workflow sending email / Microsoft Teams notifications on rehydration or failures. | ऑटोमैटिक नोटिफिकेशन सिस्टम जो रीहाइड्रेशन पूरा होने या एरर आने पर ईमेल/Teams मैसेज भेजता है। |
| 13 | **Log Analytics Workspace** | Central log repository aggregating storage, function, policy, and rehydration telemetry. | सभी लॉग्स को एक जगह जमा करने वाला डेटा स्टोर जहाँ KQL क्वेरी चलाई जाती हैं। |
| 14 | **Azure Monitor & Workbook** | Interactive dashboard and alerts for storage tiers, 90-day retention expiry, and pipeline health. | विज़ुअल डैशबोर्ड और अलर्ट सिस्टम जो स्टोरेज खर्च, टियर क्षमता और 7-साल की एक्सपायरी दिखाता है। |
| 15 | **Azure Policy** | Subscription/RG governance rules auditing or denying non-compliant Storage Accounts. | सुरक्षा नियम (Guardrail) जो बिना सही इम्यूटेबिलिटी सेटिंग के नया स्टोरेज बनने से रोकता या अलर्ट करता है। |

---

## 4. Target Lifecycle & Retention Matrix

| Age Range | Target Tier | Lifecycle Rule Action | WORM Protection |
|---|---|---|---|
| **0 – 180 days (0–6 months)** | **Hot** | Initial ingestion tier (`raw-imaging` / `hot-archive`) | Container retention active where configured |
| **181 – 540 days (6–18 months)** | **Cool** | `tierToCool` (`daysAfterModificationGreaterThan = 180`) | Protected against overwrite/delete |
| **541 – 2555 days (18 months–7 years)** | **Cold** | `tierToCold` (`daysAfterModificationGreaterThan = 540`) | Protected against overwrite/delete |
| **> 2555 days (> 7 years)** | **Delete** | `delete` (`daysAfterModificationGreaterThan = 2555`) — excludes `compliance-hold` & `archive-demo` | Blocked if WORM retention active OR Legal Hold active |

### Date Basis, Calendar-Year Limitations & WORM Precedence

- **Selected Date Basis (`daysAfterModificationGreaterThan`):**
  - Moves blobs based on their `Last-Modified` timestamp (`tier_to_cool_after_days_since_modification_greater_than = 180`, `tier_to_cold_after_days_since_modification_greater_than = 540`, `delete_after_days_since_modification_greater_than = 2555`).
  - Supported natively for `blockBlob` objects on ADLS Gen2 (`is_hns_enabled = true`) without enabling Last Access Time tracking.
  - **Limitation:** Overwriting a blob or updating blob metadata (`x-ms-meta-*`) updates `Last-Modified` and resets the day counter (unlike `daysAfterCreationGreaterThan`, which stays anchored to initial creation time).
- **Calendar-Year Approximations (`180`, `540`, `2555`):**
  - `180`, `540`, and `2555` days are **POC day-count approximations**: 6 calendar months span 181–184 days, 18 calendar months span ~547–549 days, and 7 calendar years span **2556 or 2557 days** depending on leap years (1–2 occurrences of Feb 29). Production retention policies that must guarantee full 7-calendar-year retention typically add a safety buffer (e.g., `2557`–`2560` days).
- **Lifecycle vs. WORM & Legal Hold Precedence:**
  - Lifecycle Management **never** overrides active Azure WORM time-based retention or Legal Holds. If a blob matches a `delete` rule at day 2555 while a WORM retention window or Legal Hold is active, Azure blocks deletion until retention expires and all Legal Holds are cleared.
- **Isolated Archive Demonstration (`archive-demo`):**
  - `archive-demo` is completely excluded from `azurerm_storage_management_policy` and reserved solely for synthetic Archive rehydration demonstrations.
  - **Standard vs. High Priority Rehydration:** Standard priority rehydration takes **up to 15 hours** at lower per-GB retrieval cost; High priority targets **under 1 hour** for objects under 10 GB at significantly higher per-GB retrieval cost, and Archive blobs carry a **180-day minimum storage duration** (early deletion/tier-out incurs prorated early-deletion charges).

> [!NOTE]
> For POC demonstration (where we cannot wait 180–2555 days), we parameterize the lifecycle day thresholds in Terraform variables (`lifecycle_cool_days = 180`, `lifecycle_cold_days = 540`, `lifecycle_delete_days = 2555`) and validate policy structure and container isolation cleanly.

---

## 4A. Container-Level WORM & Legal Hold Architecture (Phase 5)

- **Why Container-Level WORM:** Because ADLS Gen2 (`is_hns_enabled = true`) does not support Blob Versioning, Azure enforces WORM at the **container level** (`azurerm_storage_container_immutability_policy` + ARM Legal Hold APIs). While immutable on HNS, blobs and directories cannot be modified, overwritten, renamed, moved, or deleted.
- **Time-Based Retention (`2555` days):** Calculated from each blob's **creation/write timestamp** (`blob_creation + 2555 days = retention expiry`), **not** from the container policy creation date. Adding an unlocked 2555-day policy protects blobs immediately based on their individual creation dates + 2555 days.
- **Unlocked vs. Locked Policy Behavior:**
  - **Unlocked (`locked = false`, POC Default):** Protects blobs against overwrite and deletion while allowing an authorized admin to modify retention days or delete the policy/container during POC cleanup (`terraform destroy`).
  - **Locked (`locked = true`, Irreversible):** Once locked, **cannot be unlocked or deleted by anyone (including Subscription Owners or Microsoft Support)**. Retention period can only be **extended** (up to 5 times), never shortened; containers and the parent Storage Account **cannot be deleted** until every blob's 7-year retention expires.
- **Legal Hold (`CASE2026POC`):**
  - Implemented via actual Azure container-level Legal Hold (`az storage container legal-hold set/clear`, backed by ARM `setLegalHold` / `clearLegalHold` APIs), **not** ordinary `x-ms-meta-*` metadata tags.
  - A Legal Hold has no fixed expiry date—it remains active indefinitely until explicitly cleared.
  - When both a Time-Based Retention policy and a Legal Hold exist (e.g., `compliance-hold`), clearing the Legal Hold leaves the 2555-day time-based retention policy active until expiry.

---

## 4B. DICOM Metadata Pipeline, Managed Identity & Flex Consumption Networking (Phase 6)

- **Hosting Plan (`FC1` Flex Consumption, Python 3.11):** Unlike classic `Y1` Consumption (which requires Azure Files keys and lacks VNet integration), **Flex Consumption (`FC1`)** supports both **passwordless `UserAssignedIdentity` host storage** (`shared_access_key_enabled = false` on `stmedimgpocfn<suffix>`) and **regional VNet integration** (`Microsoft.App/environments` delegation + `Microsoft.Storage` & `Microsoft.AzureCosmosDB` Service Endpoints). This keeps `default_action = "Deny"` intact on both Storage Accounts.
- **Least-Privilege RBAC (`id-medimg-poc-func`):**
  - `Storage Blob Data Contributor` on `stmedimgpocimgixxbu9` (read DICOM blobs + set non-PHI `x-ms-meta-*` metadata; WORM still prevents deletion/overwrite).
  - `Storage Blob Data Owner`, `Storage Queue Data Contributor`, `Storage Table Data Contributor` on dedicated Function Host Storage `stmedimgpocfn<suffix>`.
  - `Cosmos DB Built-in Data Contributor` (`00000000-0000-0000-0000-000000000002`) on `cosmos-medimg-poc-<suffix>` (`local_authentication_enabled = false`).
- **Event Grid & Recursion Safety:** System Topic (`evgt-medimg-poc`) subscribes strictly to `Microsoft.Storage.BlobCreated` on `raw-imaging/` with `.dcm` suffix filtering (`subject_filter`). Setting `x-ms-meta-*` metadata does not emit `BlobCreated`, and `dicom_processor.py` performs ETag + Cosmos `create_item` idempotency checks.
- **Two-Step Event Grid Deployment:** `enable_eventgrid_function_subscription` defaults to `false` until `functions/` Python code is published (`az functionapp deployment source config-zip`), preventing Event Grid's synchronous endpoint-validation handshake from failing on an empty Function App.

---

## 5. Estimated POC Resource Cost Assumptions

All estimates below are **POC assumptions** for a short-lived (e.g., 7–14 day) demonstration using < 100 MB of synthetic DICOM files in a standard region (e.g., East US / Central India). Actual Azure billing varies by region and usage.

| Resource | POC Configuration | Estimated Monthly Run-Rate (Assumed) | Notes |
|---|---|---|---|
| **Storage Account (Imaging - RA-GRS)** | < 1 GB synthetic DICOMs, Hot/Cool/Cold | ~$0.05 – $0.20 / mo | Low-volume data + minimal transactions |
| **Storage Account (Func Host - LRS)** | < 100 MB | ~$0.02 / mo | Minimal host metadata |
| **Azure Functions (Linux Y1 Consumption)** | < 10,000 executions | $0.00 / mo | Covered by Azure monthly free grant (1M executions) |
| **Azure Event Grid** | < 10,000 events | $0.00 / mo | First 100,000 operations/month free |
| **Azure Cosmos DB (Serverless)** | < 1 GB data, < 10,000 RUs | ~$1.25 / mo (or $0 Free Tier) | Serverless bills a 5 GB storage minimum (~$0.25/GB) |
| **Azure Logic Apps (Consumption)** | < 100 action runs | < $0.05 / mo | Pay-per-action (~$0.000025/action) |
| **Log Analytics Workspace** | Pay-As-You-Go (< 1 GB/day) | ~$0.50 – $2.30 / mo | Minimal diagnostic ingestion |
| **Azure Monitor Workbook & Policy** | Native Azure features | $0.00 / mo | No base charge (alert rules ~ $0.10/rule/mo) |
| **Total Estimated POC Cost** | **Full Stack Running** | **~$2.00 – $4.00 / month** | Run `terraform destroy` right after demo to stop charges |

---

## 6. Repository & Terraform Project Structure

```text
azure-medical-imaging-poc/
├── terraform/
│   ├── main.tf
│   ├── variables.tf
│   ├── outputs.tf
│   ├── providers.tf
│   ├── storage.tf
│   ├── lifecycle.tf
│   ├── monitoring.tf
│   ├── identity.tf
│   ├── eventgrid.tf
│   ├── function.tf
│   ├── policy.tf
│   ├── cosmos.tf
│   ├── logicapp.tf
│   ├── terraform.tfvars.example
│   └── modules/
│       ├── storage_datalake/
│       ├── function_pipeline/
│       ├── monitoring_observability/
│       └── governance_policy/
├── functions/
│   ├── function_app.py
│   ├── dicom_processor.py
│   ├── rehydration.py
│   ├── host.json
│   └── requirements.txt
├── policies/
│   └── storage-immutability-policy.json
├── monitoring/
│   ├── workbook.json
│   └── queries.kql
├── scripts/
│   ├── generate_synthetic_dicom.py
│   ├── upload_sample.py
│   ├── validate_lifecycle.py
│   ├── validate_worm.py
│   └── estimate_cost.py
├── sample-data/
│   └── (synthetic DICOM files generated locally)
├── docs/
│   ├── architecture.md
│   ├── deployment.md
│   ├── testing.md
│   ├── troubleshooting.md
│   ├── cost-analysis.md
│   └── presentation-and-interview.md
└── README.md
```
