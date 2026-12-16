export const brand = {
  company: "PRIME Prototypes",
  companyUrl: "https://PRIMEprototypes.com/",
  product: "Landscape Logics",
  launchModel: "free" as "free" | "dollar",
  // The web app (Studio), on the landscape-logics Firebase project. The landing page is landscapelogics.com itself.
  appUrl: "https://app.landscapelogics.com",
  githubUrl: "https://github.com/bcarrick",
  githubLabel: "Find us on GitHub",
  // Replace with verified public release URLs when the apps launch.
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
      "Landscape Logics pairs the web-based Studio with a Field companion for iOS, Android, and browser. This page links a Windows beta and an Android beta. The Android app asks you to sign in. iOS and the web app are still on the way, and nothing here links to the App Store or Google Play.",
  },
  {
    question: "Is it just for lawn-care businesses?",
    answer:
      "No. Property care is a natural fit, but Landscape Logics is being built for small field-service businesses more broadly. The focus is simple: the jobs you do and the customers you do them for.",
  },
  {
    question: "Can I try it or download it today?",
    answer:
      "Windows and Android beta builds are on this page. The Android app requires a sign-in. iOS and the web app are still gathering a launch list. The gallery shows real locally compiled browser builds with built-in sample data, not mockups or proof of an app-store release.",
  },
  {
    question: "How can I help shape Landscape Logics?",
    answer:
      "Start by joining the launch list. When access opens, use it in your real working day and tell us what helps, what gets in the way, and what's missing. You can also find the maker on GitHub; public Landscape Logics repository links will be added when available.",
  },
];
