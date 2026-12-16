export const brand = {
  company: "PRIME Prototypes",
  companyUrl: "https://PRIMEprototypes.com/",
  product: "Landscape Logics",
  launchModel: "free" as "free" | "dollar",
  // The web app (Studio), on the landscape-logics Firebase project. The landing page is landscapelogics.com itself.
  appUrl: "https://app.landscapelogics.com",
  githubUrl: "https://github.com/bcarrick",
  githubLabel: "Find us on GitHub",
  // iPhone and Mac are invite-only through TestFlight, so they have no public link.
  releases: { ios: null, android: null, web: null } as Record<
    string,
    string | null
  >,
  heroImage: "/hero-garden.svg",
};

export const faqs = [
  {
    question: "Who is Landscape Logics for?",
    answer:
      "Landscape Logics is for small property-care and field-service businesses, the technicians doing the work, and solo operators wearing every hat. If you want a lighter way to manage jobs and customers, you're who we're building for.",
  },
  {
    question: "Is Landscape Logics really going to be free?",
    answer:
      "A free launch is our working plan. We're also considering a simple $1 launch—not a maze of pricing tiers. The final launch model and any source-code license will be made clear before you download. Joining the launch list costs nothing.",
  },
  {
    question: "Can I use it on my phone and my computer?",
    answer:
      "Yes. Studio runs in the browser at app.landscapelogics.com, and Field is the companion for the site visit. Windows and Android beta builds are on this page, and the Android app asks you to sign in. The iPhone and Mac apps are invite-only through TestFlight, and nothing here links to the App Store or Google Play.",
  },
  {
    question: "Is it just for lawn-care businesses?",
    answer:
      "No. Property care is a natural fit, but Landscape Logics is being built for small field-service businesses more broadly. The focus is simple: the jobs you do and the customers you do them for.",
  },
  {
    question: "Can I try it or download it today?",
    answer:
      "Yes. Studio is live in an invite-only beta at app.landscapelogics.com, and Windows and Android beta builds are on this page; the Android app requires a sign-in. For iPhone or Mac, request a TestFlight invite, since there's no public download for either. The screenshots on this page are real captures of the current builds with built-in sample data, not mockups.",
  },
  {
    question: "How can I help shape Landscape Logics?",
    answer:
      "Start by joining the launch list. When access opens, use it in your real working day and tell us what helps, what gets in the way, and what's missing. You can also find the maker on GitHub; public Landscape Logics repository links will be added when available.",
  },
];
