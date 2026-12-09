const localHosts = ["127.0.0.1", "localhost", "[::1]"];

export function invitationMailMode(origin: string) {
  const url = new URL(origin);
  const local = localHosts.includes(url.hostname);
  const mode = process.env.INVITATION_MAIL_MODE;
  if (mode === "local" && local) return "local";
  if (mode === "smtp" && !local && url.protocol === "https:") return "smtp";
  return null;
}

export function invitationSmtpSettings(origin: string) {
  const mode = invitationMailMode(origin);
  const local = mode === "local";
  const host = process.env.INVITATION_SMTP_HOST ?? (local ? "127.0.0.1" : "");
  const port = Number(process.env.INVITATION_SMTP_PORT ?? (local ? "2525" : "587"));
  const user = process.env.INVITATION_SMTP_USER;
  const pass = process.env.INVITATION_SMTP_PASSWORD;
  const address = local ? "no-reply@hvac.example.invalid" : process.env.INVITATION_SMTP_FROM;
  if (!mode || !host || (local && !localHosts.includes(host)) ||
      !Number.isInteger(port) || port < 1 || port > 65535 ||
      !address || !/^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/.test(address) ||
      (!local && (!user || !pass))) {
    throw new Error("invalid_invitation_smtp_configuration");
  }
  return {
    transport: {
      host,
      port,
      secure: !local && port === 465,
      ignoreTLS: local,
      requireTLS: !local && port !== 465,
      ...(user && pass && !local ? { auth: { user, pass } } : {}),
    },
    from: { name: local ? "Teren razvoj" : "Teren", address },
  };
}

export function visitDispatchEnabled(origin: string) {
  return process.env.VISIT_DISPATCH_MAIL_ENABLED === "true" && Boolean(invitationMailMode(origin));
}
