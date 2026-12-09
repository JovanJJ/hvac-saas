import Link from "next/link";
import { SiteAddress } from "./site-address";

export function SiteDirections({
  address,
  canEditAddress,
}: {
  address: string;
  canEditAddress: boolean;
}) {
  return (
    <SiteAddress
      key={address}
      address={address}
      correction={canEditAddress && <Link href="/sites">Uredi adresu u registru lokacija</Link>}
    />
  );
}
