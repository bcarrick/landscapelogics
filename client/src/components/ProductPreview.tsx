import { useState } from "react";
import {
  ArrowUpRight,
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Circle,
  ClipboardList,
  LayoutDashboard,
  MapPin,
  Plus,
  Search,
  Settings2,
  Sprout,
  Users,
} from "lucide-react";

const jobs = [
  {
    name: "Lawn care & maintenance",
    customer: "Oliver Residence",
    address: "124 Oak Street",
    time: "9:00 AM",
    color: "green",
    initials: "OR",
  },
  {
    name: "Seasonal garden cleanup",
    customer: "The Wilsons",
    address: "86 Maple Avenue",
    time: "11:00 AM",
    color: "sand",
    initials: "TW",
  },
  {
    name: "Property maintenance",
    customer: "Cedar House",
    address: "45 Cedar Lane",
    time: "1:30 PM",
    color: "purple",
    initials: "CH",
  },
];

export function PhonePreview() {
  return (
    <div
      className="phone-device"
      aria-label="Illustrative Groundwork mobile interface"
    >
      <div className="phone-status">
        <span>9:41</span>
        <span className="phone-island" />
        <span>▰ ▰</span>
      </div>
      <div className="phone-content">
        <div className="phone-top">
          <div className="phone-wordmark">
            <Sprout size={17} />
            <b>groundwork.</b>
          </div>
          <span className="tiny-avatar">JD</span>
        </div>
        <span className="phone-greeting">LET'S GET TO WORK</span>
        <h3>Your day, at a glance.</h3>
        <p className="phone-date">Monday, September 14</p>
        <div className="phone-stats">
          <div>
            <b>03</b>
            <span>Today's jobs</span>
          </div>
          <div>
            <b>01</b>
            <span>Completed</span>
          </div>
        </div>
        <div className="phone-section-label">
          <b>Today's jobs</b>
          <span>
            View all <ChevronRight size={11} />
          </span>
        </div>
        {jobs.map((job, index) => (
          <div className="phone-job" key={job.name}>
            <div className="phone-job-head">
              <span>
                <i className={`job-dot ${job.color}`} />
                {job.time}
              </span>
              <span className={`micro-status ${index === 0 ? "done" : ""}`}>
                {index === 0 ? "Completed" : "Upcoming"}
              </span>
            </div>
            <b>{job.name}</b>
            <span>{job.customer}</span>
            <div className="phone-address">
              <MapPin size={10} />
              {job.address}
              <ArrowUpRight size={11} />
            </div>
          </div>
        ))}
        <div className="phone-bottom">
          <span className="selected">
            <LayoutDashboard size={17} />
            Home
          </span>
          <span>
            <ClipboardList size={17} />
            Jobs
          </span>
          <span>
            <Users size={17} />
            Customers
          </span>
          <span>
            <Settings2 size={17} />
            More
          </span>
        </div>
      </div>
    </div>
  );
}

export function DesktopPreview() {
  const [tab, setTab] = useState<"jobs" | "customers">("jobs");
  const [completed, setCompleted] = useState<string[]>([jobs[0].name]);
  const [query, setQuery] = useState("");
  const filteredJobs = jobs.filter(j =>
    `${j.name} ${j.customer}`.toLowerCase().includes(query.toLowerCase())
  );
  return (
    <div className="desktop-preview">
      <div className="browser-bar">
        <span className="browser-dots">
          <i />
          <i />
          <i />
        </span>
        <span>
          <span className="address-lock">◇</span> Groundwork · Product concept
        </span>
        <ArrowUpRight size={13} />
      </div>
      <div className="desktop-app">
        <aside className="app-sidebar">
          <div className="app-brand">
            <Sprout size={21} />
            <b>groundwork.</b>
          </div>
          <div className="app-workspace">
            <span className="workspace-avatar">G</span>
            <div>
              Greenfield Care<small>Example workspace</small>
            </div>
            <ChevronDown size={12} />
          </div>
          <small className="sidebar-heading">WORKSPACE</small>
          <button
            className={tab === "jobs" ? "active" : ""}
            onClick={() => setTab("jobs")}
          >
            <ClipboardList size={16} />
            Jobs<span>3</span>
          </button>
          <button
            className={tab === "customers" ? "active" : ""}
            onClick={() => setTab("customers")}
          >
            <Users size={16} />
            Customers
          </button>
          <div className="sidebar-footer">
            <span className="tiny-avatar">JD</span>
            <div>
              Jamie Davis<small>Solo operator</small>
            </div>
          </div>
        </aside>
        <div className="app-main">
          <div className="app-breadcrumb">
            Workspace <ChevronRight size={12} />
            {tab === "jobs" ? "Your jobs" : "Your customers"}
            <span className="concept-tag">ILLUSTRATIVE PREVIEW</span>
          </div>
          <div className="app-title">
            <div>
              <h3>
                {tab === "jobs"
                  ? "A little clarity for your day."
                  : "Good work starts with good people."}
              </h3>
              <p>
                {tab === "jobs"
                  ? "The right details. Right where you need them."
                  : "Your customer details, together in one place."}
              </p>
            </div>
            <span className="app-date">MON, SEP 14</span>
          </div>
          <div className="app-summary">
            <div>
              <span>{tab === "jobs" ? "Today's jobs" : "Customers"}</span>
              <b>
                03 <small>Keep it manageable</small>
              </b>
            </div>
            <div>
              <span>{tab === "jobs" ? "Completed" : "Your business"}</span>
              <b>
                {tab === "jobs" ? `0${completed.length}` : "01"}{" "}
                <small>
                  {tab === "jobs" ? "One job at a time" : "Built around you"}
                </small>
              </b>
            </div>
            <div>
              <span>The goal</span>
              <b className="summary-text">
                Less busywork.
                <Sprout size={25} />
              </b>
            </div>
          </div>
          <div className="app-list-head">
            <div
              className="app-tabs"
              role="tablist"
              aria-label="Product preview"
            >
              <button
                role="tab"
                aria-selected={tab === "jobs"}
                onClick={() => setTab("jobs")}
                className={tab === "jobs" ? "active" : ""}
              >
                Your jobs
              </button>
              <button
                role="tab"
                aria-selected={tab === "customers"}
                onClick={() => setTab("customers")}
                className={tab === "customers" ? "active" : ""}
              >
                Customers
              </button>
            </div>
            <label className="app-search">
              <Search size={14} />
              <input
                aria-label="Search sample jobs and customers"
                placeholder="Search preview…"
                value={query}
                onChange={e => setQuery(e.target.value)}
              />
            </label>
          </div>
          <div
            className="app-table"
            role="tabpanel"
            aria-label={tab === "jobs" ? "Sample jobs" : "Sample customers"}
          >
            <div className="table-header">
              <span>{tab === "jobs" ? "JOB / CUSTOMER" : "CUSTOMER"}</span>
              <span>{tab === "jobs" ? "TIME" : "PROPERTY"}</span>
              <span>{tab === "jobs" ? "STATUS" : "SERVICE"}</span>
            </div>
            {filteredJobs.map(job => (
              <div className="table-row" key={job.name}>
                <div>
                  <span className={`table-avatar ${job.color}`}>
                    {job.initials}
                  </span>
                  <span>
                    <b>{tab === "jobs" ? job.name : job.customer}</b>
                    <small>{tab === "jobs" ? job.customer : job.address}</small>
                  </span>
                </div>
                <span className="table-time">
                  {tab === "jobs" ? job.time : job.address}
                </span>
                {tab === "jobs" ? (
                  <button
                    className={`table-status ${completed.includes(job.name) ? "complete" : ""}`}
                    onClick={() =>
                      setCompleted(c =>
                        c.includes(job.name)
                          ? c.filter(n => n !== job.name)
                          : [...c, job.name]
                      )
                    }
                    aria-label={`Mark ${job.name} ${completed.includes(job.name) ? "upcoming" : "complete"}`}
                  >
                    {completed.includes(job.name) ? (
                      <Check size={11} />
                    ) : (
                      <Circle size={9} />
                    )}
                    {completed.includes(job.name) ? "Completed" : "Upcoming"}
                  </button>
                ) : (
                  <span className="customer-service">Property care</span>
                )}
              </div>
            ))}
            {filteredJobs.length === 0 && (
              <p className="empty-preview">
                No sample results. Try “lawn” or “Wilson”.
              </p>
            )}
          </div>
          <div className="app-bottom-note">
            <Sprout size={14} />A simpler day starts with the groundwork.
            <span>Sample data · Try the tabs above</span>
          </div>
        </div>
      </div>
    </div>
  );
}
