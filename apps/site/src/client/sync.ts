import type { Lang } from "../lang";
import { openSyncService } from "../sync/service";
import type { Screen } from "../sync/words";

const place = document.querySelector<HTMLElement>("[data-sync]");
const service = await openSyncService();
if (place && service) {
  const { mount } = await import("../sync/App");
  mount(place, service, document.documentElement.lang as Lang, place.dataset.sync as Screen);
}
