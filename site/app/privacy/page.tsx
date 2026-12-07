import type { Metadata } from "next";
import { LegalLayout } from "@/components/legal-layout";

export const metadata: Metadata = {
  title: "Privacy · Olma",
  description: "How Olma handles the information you share when joining the waitlist.",
  robots: { index: true, follow: true },
};

export default function PrivacyPage() {
  return (
    <LegalLayout title="Privacy" lastUpdated="16 May 2026">
      <p>
        We respect your privacy. This page explains what we collect when you join the
        Olma waitlist and what we do with it.
      </p>

      <h2 className="text-[17px] font-medium pt-3">1. What we collect</h2>
      <p>When you join the waitlist we collect:</p>
      <ul className="list-disc pl-5 space-y-1">
        <li>Your first name</li>
        <li>Your email address</li>
        <li>
          A timestamp and a hidden anti-spam field, used to filter automated
          submissions
        </li>
      </ul>
      <p>We do not use cookies on this site for tracking or advertising.</p>

      <h2 className="text-[17px] font-medium pt-3">2. Why we collect it</h2>
      <p>
        We use your name and email to let you know when Olma is ready and to share
        occasional product updates beforehand. The timestamp and anti-spam field are
        used only to weed out bot signups.
      </p>

      <h2 className="text-[17px] font-medium pt-3">3. How we store it</h2>
      <p>
        Your information is stored securely with our email service provider. We keep
        it until Olma launches, or until you ask us to remove it, whichever comes
        first.
      </p>

      <h2 className="text-[17px] font-medium pt-3">4. Sharing</h2>
      <p>
        We do not sell, rent or share your information with third parties. The only
        processor we share it with is the email service provider that helps us
        deliver our waitlist communications.
      </p>

      <h2 className="text-[17px] font-medium pt-3">5. Your rights</h2>
      <p>You can ask us at any time to:</p>
      <ul className="list-disc pl-5 space-y-1">
        <li>Send you a copy of the information we hold about you</li>
        <li>Correct anything that's wrong</li>
        <li>Delete your information from our records</li>
      </ul>
      <p>
        To do any of the above, email{" "}
        <a className="underline" href="mailto:hey@other-shapes.com">
          hey@other-shapes.com
        </a>
        .
      </p>

      <h2 className="text-[17px] font-medium pt-3">6. Who's responsible</h2>
      <p>
        Olma is operated by Other Shapes Ltd, a company registered in England and
        Wales, which acts as the data controller for the personal information
        described above.
      </p>

      <h2 className="text-[17px] font-medium pt-3">7. Contact</h2>
      <p>
        For any questions about this policy, email{" "}
        <a className="underline" href="mailto:hey@other-shapes.com">
          hey@other-shapes.com
        </a>
        .
      </p>
    </LegalLayout>
  );
}
