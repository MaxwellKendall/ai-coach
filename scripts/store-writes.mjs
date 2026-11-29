// The App Store Connect writes that follow a processed build: subscription copy, then the version listing.
// Both take the same `build` ({ number, id }) so a refused subscription write can't lose the build (TKL-1129).
import { EDITABLE_VERSION_STATES, keptCopyLines } from "./release-lib.mjs";
import { applySubscriptionPlan } from "./subscriptions.mjs";

/**
 * Writes the subscription plan. Locked copy (409 UNMODIFIABLE) stays as App Store Connect has it and is
 * returned as report lines, not thrown; any other error throws. Fills in the ids of created products.
 */
export async function writeSubscriptions(client, plan, { appId, groupIds, build }) {
  const locked = [];
  const created = await applySubscriptionPlan(client, plan, { appId, groupIds, locked });
  for (const item of plan.submit || []) {
    if (!item.id && created.get(item.productId)) item.id = created.get(item.productId);
  }
  return keptCopyLines(locked, { buildNumber: build?.number, buildId: build?.id });
}

/** Creates or updates the version listing, attaches `build.id` and writes the review details. `preview` sends nothing. */
export async function syncListing({ client, preview, store, versionString, copy, links, notes, build, reviewer }) {
  let version = store.versions.find((item) => item.attributes.versionString === versionString);
  console.log("\nScreenshots are left as they are.");
  if (!version) {
    console.log(preview ? `Would create iOS ${versionString}.` : `Creating iOS ${versionString}.`);
    if (preview) return;
    const created = await client.post("/v1/appStoreVersions", {
      data: {
        type: "appStoreVersions",
        attributes: { platform: "IOS", versionString },
        relationships: { app: { data: { type: "apps", id: store.app.id } } },
      },
    });
    version = created.data;
    store.versions.unshift(version);
  }
  const state = version.attributes.appStoreState;
  if (!EDITABLE_VERSION_STATES.has(state)) {
    console.log(`Version ${versionString} is ${state}, so the listing is not edited.`);
    return;
  }
  console.log(preview ? `Would set the ${versionString} listing (${state}).` : `Setting the ${versionString} listing.`);
  const localizations = await client.get(`/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`);
  let localization = (localizations.data || []).find((item) => item.attributes.locale === "en-US") || localizations.data?.[0];
  const attributes = {
    description: copy.description,
    keywords: copy.keywords,
    promotionalText: copy.promotional,
    supportUrl: links.supportUrl,
    marketingUrl: links.marketingUrl,
    whatsNew: copy.whatsNew,
  };
  if (!localization) {
    if (preview) console.log("Would create the en-US version localization.");
    else localization = (await client.post("/v1/appStoreVersionLocalizations", {
      data: { type: "appStoreVersionLocalizations", attributes: { locale: "en-US", ...attributes }, relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: version.id } } } },
    })).data;
  } else if (preview) {
    console.log(`Would update ${localization.attributes.locale}: description, What's New, promotional text, keywords, support and marketing URLs.`);
  } else {
    try {
      await client.patch(`/v1/appStoreVersionLocalizations/${localization.id}`, { data: { type: "appStoreVersionLocalizations", id: localization.id, attributes } });
    } catch (error) {
      if (!/whatsNew|whats.new/i.test(error.message)) throw error;
      console.log("What's New was refused (usual for the first version). Sending the listing without it.");
      const { whatsNew, ...rest } = attributes;
      void whatsNew;
      await client.patch(`/v1/appStoreVersionLocalizations/${localization.id}`, { data: { type: "appStoreVersionLocalizations", id: localization.id, attributes: rest } });
    }
  }
  if (preview) console.log(`Would set the app name, subtitle and privacy policy URL.`);
  else await patchAppInfo(client, store.app.id, links);
  if (build?.id) {
    console.log(preview ? `Would attach build ${build.number}.` : `Attaching build ${build.number} (${build.id}).`);
    if (!preview) {
      await client.patch(`/v1/appStoreVersions/${version.id}`, {
        data: { type: "appStoreVersions", id: version.id, relationships: { build: { data: { type: "builds", id: build.id } } } },
      });
    }
  } else console.log("No new build to attach.");
  await writeReviewDetails(client, version.id, notes, reviewer, preview);
}

async function patchAppInfo(client, appId, links) {
  const infos = await client.get(`/v1/apps/${appId}/appInfos?include=appInfoLocalizations&limit=5`);
  const localization = (infos.included || []).find((item) => item.type === "appInfoLocalizations" && item.attributes.locale === "en-US")
    || (infos.included || []).find((item) => item.type === "appInfoLocalizations");
  if (!localization) {
    console.log("No app info localization to update (name, subtitle, privacy URL).");
    return;
  }
  await client.patch(`/v1/appInfoLocalizations/${localization.id}`, {
    data: {
      type: "appInfoLocalizations",
      id: localization.id,
      attributes: { name: links.name, subtitle: links.subtitle, privacyPolicyUrl: links.privacyPolicyUrl },
    },
  });
}

async function writeReviewDetails(client, versionId, reviewText, { contact, demoEmail, demoPassword, phone }, preview) {
  let existing;
  try {
    existing = (await client.get(`/v1/appStoreVersions/${versionId}/appStoreReviewDetail`)).data;
  } catch (error) {
    if (error.status !== 404) throw error;
  }
  const contactPhone = phone || existing?.attributes?.contactPhone;
  const hasPhone = Boolean(existing?.attributes?.contactPhone);
  console.log(`Review contact phone: ${hasPhone || phone ? "available" : "missing"}. Demo account: ${demoEmail}. Notes: ${reviewText.length} characters.`);
  if (!contactPhone) {
    throw new Error("Review contact phone is missing. Set ASC_CONTACT_PHONE in .env (it is not committed).");
  }
  const attributes = {
    contactFirstName: contact.firstName,
    contactLastName: contact.lastName,
    contactEmail: contact.email,
    contactPhone,
    demoAccountName: demoEmail,
    demoAccountPassword: demoPassword,
    demoAccountRequired: true,
    notes: reviewText,
  };
  if (preview) {
    console.log("Would set review contact, the demo account from the environment, and the notes. Nothing was sent.");
    return;
  }
  if (existing?.id) {
    await client.patch(`/v1/appStoreReviewDetails/${existing.id}`, { data: { type: "appStoreReviewDetails", id: existing.id, attributes } });
  } else {
    await client.post("/v1/appStoreReviewDetails", {
      data: {
        type: "appStoreReviewDetails",
        attributes,
        relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: versionId } } },
      },
    });
  }
}
