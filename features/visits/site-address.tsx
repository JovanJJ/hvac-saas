"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";

export function SiteAddress({
  address,
  correction,
}: {
  address: string;
  correction?: ReactNode;
}) {
  const destination = address.trim();
  const [copyStatus, setCopyStatus] = useState<"copied" | "manual" | null>(null);
  const manualAddress = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (copyStatus === "manual") {
      manualAddress.current?.focus();
      manualAddress.current?.select();
    }
  }, [copyStatus]);

  async function copyAddress() {
    try {
      await navigator.clipboard.writeText(destination);
      setCopyStatus("copied");
    } catch {
      if (manualAddress.current) {
        manualAddress.current.focus();
        manualAddress.current.select();
      }
      setCopyStatus("manual");
    }
  }

  if (!destination) {
    return (
      <div className="space-y-2">
        <p>Adresa lokacije nije uneta.</p>
        {correction}
      </div>
    );
  }

  const query = new URLSearchParams({
    api: "1",
    travelmode: "driving",
    destination,
  });

  return (
    <div className="space-y-2">
      <p className="select-text break-words">{destination}</p>
      <div className="flex flex-wrap gap-2">
        <a
          className="button secondary"
          href={`https://www.google.com/maps/dir/?${query}`}
          target="_blank"
          rel="noopener noreferrer"
        >
          Otvori u Google mapama
        </a>
        <button className="button secondary" type="button" onClick={copyAddress}>
          Kopiraj adresu
        </button>
      </div>
      {copyStatus === "copied" && <p role="status">Adresa je kopirana.</p>}
      {copyStatus === "manual" && (
        <div>
          <p role="status">Automatsko kopiranje nije dostupno. Kopirajte označenu adresu.</p>
          <label>
            Adresa za ručno kopiranje
            <input ref={manualAddress} value={destination} readOnly onFocus={(event) => event.currentTarget.select()} />
          </label>
        </div>
      )}
    </div>
  );
}
