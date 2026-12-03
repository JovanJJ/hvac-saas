import pg from "pg";
import { reportFailure } from "./database.mjs";

const [mode, organization, versionText, plan, limitText, operation, ...flags] = process.argv.slice(2);
const uuid = value => typeof value === "string" &&
  /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value);
const positiveInt = value => /^\d+$/.test(value ?? "") &&
  Number(value) > 0 && Number(value) <= 2147483647;
const devicesReviewed = flags.includes("--devices-reviewed");
const validFlags = flags.length <= 1 && flags.every(flag => flag === "--devices-reviewed");
const inspect = mode === "inspect" && versionText === undefined;
const transition = (mode === "preview" || mode === "apply") &&
  positiveInt(versionText) && positiveInt(limitText) &&
  ((plan === "solo" && Number(limitText) === 1) || (plan === "tim" && Number(limitText) >= 5)) &&
  uuid(operation) && validFlags;

if (!uuid(organization) || (!inspect && !transition)) {
  console.error("Usage: npm run workspace:plan -- inspect ORG_UUID");
  console.error("       npm run workspace:plan -- preview|apply ORG_UUID VERSION solo|tim LIMIT OPERATION_UUID [--devices-reviewed]");
  process.exitCode = 1;
} else if (!process.env.WORKSPACE_PLAN_OPERATOR_DATABASE_URL) {
  console.error("WORKSPACE_PLAN_OPERATOR_DATABASE_URL is required for this operator command.");
  process.exitCode = 1;
} else {
  const db = new pg.Client({
    connectionString: process.env.WORKSPACE_PLAN_OPERATOR_DATABASE_URL,
    connectionTimeoutMillis: 10000,
  });
  db.on("error", () => {});
  try {
    await db.connect();
    const { rows: [{ result }] } = await db.query(
      "select hvac_operator.change_workspace_plan($1,$2,$3,$4,$5,$6,$7) as result",
      [organization, inspect ? null : Number(versionText), plan ?? null,
        inspect ? null : Number(limitText), operation ?? null, mode === "apply", devicesReviewed],
    );
    console.log(JSON.stringify(result, null, 2));
    if (result.state === "blocked") process.exitCode = 2;
  } catch (error) {
    reportFailure(error);
  } finally {
    await db.end();
  }
}
