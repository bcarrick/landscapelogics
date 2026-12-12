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
      "Landscape Logics pairs the web-based Studio with a Field companion for iOS, Android, and browser. Access on this page is currently upcoming; it does not link to an App Store, Google Play, or public web release yet. Choose your preferred platform when you join the list.",
  },
  {
    question: "Is it just for lawn-care businesses?",
    answer:
      "No. Property care is a natural fit, but Landscape Logics is being built for small field-service businesses more broadly. The focus is simple: the jobs you do and the customers you do them for.",
  },
  {
    question: "Can I try it or download it today?",
    answer:
      "We're gathering interest ahead of launch. Join the launch list to register for access; a confirmed release date and download links aren't available on this page yet. The gallery shows real locally compiled browser builds with built-in sample data, not mockups or proof of an app-store release.",
  },
  {
    question: "How can I help shape Landscape Logics?",
    answer:
      "Start by joining the launch list. When access opens, use it in your real working day and tell us what helps, what gets in the way, and what's missing. You can also find the maker on GitHub; public Landscape Logics repository links will be added when available.",
  },
];
