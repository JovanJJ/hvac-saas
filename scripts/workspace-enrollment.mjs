import { reportFailure, withDatabase } from "./database.mjs";

const [mode, id, cursor, ...rest] = process.argv.slice(2);
const uuid = value => typeof value === "string" &&
  /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value);
const directory = mode === "accounts" || mode === "companies";
const search = id?.trim();
const validDirectory = directory && search?.length > 0 &&
  search.length <= (mode === "accounts" ? 254 : 120) &&
  (cursor === undefined || uuid(cursor));
const validEnrollment = cursor === undefined && (
  (mode === "pending" && (id === undefined || uuid(id))) ||
  (["approve", "decline"].includes(mode) && uuid(id))
);
const valid = rest.length === 0 && (validDirectory || validEnrollment);
const connection = process.env.WORKSPACE_ENROLLMENT_OPERATOR_DATABASE_URL;
if (!valid) {
  console.error("Usage: npm run workspace:enrollment -- pending [AFTER_UUID] | approve REQUEST_UUID | decline REQUEST_UUID");
  console.error("       npm run workspace:enrollment -- accounts|companies SEARCH [AFTER_UUID]");
  process.exitCode = 1;
} else if (!connection) {
  console.error("WORKSPACE_ENROLLMENT_OPERATOR_DATABASE_URL is required.");
  process.exitCode = 1;
} else {
  await withDatabase(async db => {
    if (directory) {
      const sql = mode === "accounts"
        ? "select * from hvac_operator.directory_accounts($1,$2)"
        : "select * from hvac_operator.directory_workspaces($1,$2)";
      const { rows } = await db.query(sql, [search, cursor ?? null]);
      const results = rows.slice(0, 25);
      console.log(JSON.stringify({
        results,
        nextCursor: rows.length > results.length ? results.at(-1).id : null,
      }, null, 2));
      return;
    }
    if (mode === "pending") {
      const { rows } = await db.query(
        "select * from hvac_operator.pending_workspace_enrollments($1)",
        [id ?? null],
      );
      console.log(JSON.stringify({
        requests: rows,
        nextCursor: rows.length === 50 ? rows.at(-1).id : null,
      }, null, 2));
      return;
    }
    const { rows: [{ result }] } = await db.query(
      "select hvac_operator.decide_workspace_enrollment($1,$2) as result",
      [id, mode === "approve" ? "approved" : "declined"],
    );
    console.log(JSON.stringify(result, null, 2));
  }, connection).catch(reportFailure);
}
