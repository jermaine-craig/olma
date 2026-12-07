import type { Metadata } from "next";
import { LegalLayout } from "@/components/legal-layout";

export const metadata: Metadata = {
  title: "Terms · Olma",
  description: "Terms covering your use of olma.app and the Olma waitlist.",
  robots: { index: true, follow: true },
};

export default function TermsPage() {
  return (
    <LegalLayout title="Terms" lastUpdated="16 May 2026">
      <p>
        These terms cover your use of olma.app and the Olma waitlist before the
        product launches.
      </p>

      <h2 className="text-[17px] font-medium pt-3">1. About the service</h2>
      <p>
        olma.app is a marketing site for Olma, a Mac dictation app currently in
        development. Joining the waitlist signs you up to receive product updates
        and a notification when Olma launches. Olma is free to use and open source
        under the MIT licence. There is no payment involved.
      </p>

      <h2 className="text-[17px] font-medium pt-3">2. Acceptable use</h2>
      <p>
        By signing up you confirm that the information you provide is accurate and
        belongs to you. Please don't sign other people up without their permission,
        and don't try to abuse, automate or interfere with the site.
      </p>

      <h2 className="text-[17px] font-medium pt-3">3. No commitment</h2>
      <p>
        We're under no obligation to launch Olma, to launch on any particular date,
        or to offer the product on any particular terms. Anyone on the waitlist may
        receive an invitation to use Olma when it's available, and we'll share the
        relevant terms at that point.
      </p>

      <h2 className="text-[17px] font-medium pt-3">4. Disclaimers</h2>
      <p>
        The site is provided as is. We aim to keep it available and accurate but we
        don't warrant that it will be error free or uninterrupted.
      </p>

      <h2 className="text-[17px] font-medium pt-3">5. Liability</h2>
      <p>
        To the maximum extent permitted by law, Other Shapes Ltd is not liable for
        any indirect or consequential loss arising from your use of this site or the
        waitlist.
      </p>

      <h2 className="text-[17px] font-medium pt-3">6. Changes</h2>
      <p>
        We may update these terms from time to time. If we make material changes
        we'll let waitlist members know by email.
      </p>

      <h2 className="text-[17px] font-medium pt-3">7. Governing law</h2>
      <p>These terms are governed by the laws of England and Wales.</p>

      <h2 className="text-[17px] font-medium pt-3">8. Contact</h2>
      <p>
        For any questions, email{" "}
        <a className="underline" href="mailto:hey@other-shapes.com">
          hey@other-shapes.com
        </a>
        .
      </p>
    </LegalLayout>
  );
}
