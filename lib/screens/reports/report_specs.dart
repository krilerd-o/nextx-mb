import '../../widgets/nx_icons.dart';
import 'package:flutter/widgets.dart';

/// How a KPI value reads: count, ฿, a rate (0..1 or 0..100), days, hours.
enum DashFmt { count, baht, rate, days, hours }

class DashKpi {
  const DashKpi(this.key, this.label, {this.fmt = DashFmt.count, this.field});

  /// Key in `kpis`.
  final String key;
  final String label;
  final DashFmt fmt;

  /// When the KPI is an object (`{count, amount}`): the field to show.
  final String? field;
}

enum DashKind { trend, bars, people }

class DashSection {
  const DashSection(this.key, this.title, {this.kind = DashKind.bars, this.field = 'count', this.series = const {}, this.baht = false});

  /// Key in the response.
  final String key;
  final String title;
  final DashKind kind;

  /// Bars / people: the value field of each row.
  final String field;

  /// Trend: row field (`counts.done` for nested) → series name.
  final Map<String, String> series;
  final bool baht;
}

class DashSpec {
  const DashSpec({required this.id, required this.path, required this.menuKey, required this.title, required this.icon, required this.kpis, required this.sections, this.mineParam = 'owners'});
  final String id;

  /// Under `/api/`.
  final String path;
  final String menuKey;
  final String title;
  final IconData icon;
  final List<DashKpi> kpis;
  final List<DashSection> sections;

  /// Query param that narrows to "mine" (user ids), null = no such filter.
  final String? mineParam;
}

/// Sales dashboards — same pages and menu keys as the web (`/api/sales-dashboard`).
const salesDashboards = <DashSpec>[
  DashSpec(
    id: 'pipeline',
    path: 'sales-dashboard/pipeline',
    menuKey: 'sales-dash-pipeline',
    title: 'สรุปไปป์ไลน์',
    icon: NxI.funnel,
    kpis: [
      DashKpi('open_now', 'มูลค่าที่เปิดอยู่', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('expected', 'คาดว่าจะได้', fmt: DashFmt.baht),
      DashKpi('opened', 'ดีลใหม่', field: 'count'),
      DashKpi('won', 'ปิดได้', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('lost', 'แพ้', field: 'count'),
      DashKpi('overdue', 'เลยกำหนดปิด', field: 'count'),
    ],
    sections: [
      DashSection('trend', 'แนวโน้ม', kind: DashKind.trend, series: {'opened': 'ดีลใหม่', 'lost': 'แพ้'}),
      DashSection('funnel', 'มูลค่าตามขั้น', field: 'amount', baht: true),
      DashSection('close_window', 'กำหนดปิด'),
      DashSection('by_owner', 'ตามผู้รับผิดชอบ', field: 'amount', baht: true),
      DashSection('risks', 'ความเสี่ยง'),
    ],
  ),
  DashSpec(
    id: 'forecast',
    path: 'sales-dashboard/forecast',
    menuKey: 'sales-dash-forecast',
    title: 'คาดการณ์ยอดขาย',
    icon: NxI.trendUp,
    kpis: [
      DashKpi('weighted', 'ถ่วงน้ำหนัก', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('raw', 'ยอดรวม', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('commit', 'Commit', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('won', 'ปิดได้แล้ว', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('overdue', 'เลยกำหนด', field: 'count'),
      DashKpi('nodate', 'ไม่มีวันปิด', field: 'count'),
    ],
    sections: [
      DashSection('months', 'รายเดือน', kind: DashKind.trend, baht: true, series: {'weighted': 'ถ่วงน้ำหนัก', 'won': 'ปิดได้'}),
      DashSection('stages', 'ตามขั้น (ถ่วงน้ำหนัก)', field: 'weighted', baht: true),
      DashSection('owners', 'ตามผู้รับผิดชอบ', field: 'weighted', baht: true),
    ],
  ),
  DashSpec(
    id: 'deal',
    path: 'sales-dashboard/deal',
    menuKey: 'sales-dash-deal',
    title: 'ผลงานดีล',
    icon: NxI.handshake,
    kpis: [
      DashKpi('win_rate_count', 'อัตราชนะ', fmt: DashFmt.rate, field: 'rate'),
      DashKpi('win_rate_amount', 'อัตราชนะ (มูลค่า)', fmt: DashFmt.rate, field: 'rate'),
      DashKpi('cycle_median_days', 'รอบขาย (มัธยฐาน)', fmt: DashFmt.days),
      DashKpi('slipped_deals', 'เลื่อนวันปิด'),
      DashKpi('lost_without_reason', 'แพ้โดยไม่ระบุเหตุผล'),
    ],
    sections: [
      DashSection('trend', 'ชนะ / แพ้', kind: DashKind.trend, series: {'won': 'ชนะ', 'lost': 'แพ้'}),
      DashSection('owners', 'ยอดชนะตามผู้รับผิดชอบ', field: 'won_amount', baht: true),
      DashSection('lost_reasons', 'เหตุผลที่แพ้'),
    ],
  ),
  DashSpec(
    id: 'quotation',
    path: 'sales-dashboard/quotation',
    menuKey: 'sales-dash-quotation',
    title: 'ใบเสนอราคา',
    icon: NxI.fileText,
    kpis: [
      DashKpi('open_now', 'มูลค่าที่เปิดอยู่', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('issued', 'ออกใหม่', field: 'count'),
      DashKpi('pending_approval', 'รออนุมัติ', field: 'count'),
      DashKpi('overdue', 'เลยกำหนด', field: 'count'),
      DashKpi('closed_sale', 'ปิดการขาย', fmt: DashFmt.baht, field: 'amount'),
    ],
    sections: [
      DashSection('trend', 'แนวโน้ม', kind: DashKind.trend, series: {'issued': 'ออกใหม่', 'closed': 'ปิดการขาย'}),
      DashSection('by_status', 'ตามสถานะ'),
      DashSection('owners', 'ตามผู้รับผิดชอบ', field: 'amount', baht: true),
    ],
  ),
  DashSpec(
    id: 'lead',
    path: 'sales-dashboard/lead',
    menuKey: 'sales-dash-lead',
    title: 'ผลงาน Lead',
    icon: NxI.userPlus,
    kpis: [
      DashKpi('created', 'Lead ใหม่'),
      DashKpi('open_now', 'เปิดอยู่', field: 'count'),
      DashKpi('converted', 'แปลงเป็นลูกค้า', field: 'count'),
      DashKpi('unqualified', 'ไม่ผ่าน'),
      DashKpi('sla_breached', 'เกิน SLA'),
      DashKpi('convert_median_days', 'วันจนแปลง (มัธยฐาน)', fmt: DashFmt.days),
    ],
    sections: [
      DashSection('trend', 'แนวโน้ม', kind: DashKind.trend, series: {'created': 'ใหม่', 'converted': 'แปลงแล้ว'}),
      DashSection('by_source', 'ตามแหล่งที่มา', field: 'created'),
      DashSection('by_status', 'ตามสถานะ'),
      DashSection('owners', 'ตามผู้รับผิดชอบ'),
    ],
  ),
  DashSpec(
    id: 'activity',
    path: 'sales-dashboard/activity',
    menuKey: 'sales-dash-activity',
    title: 'กิจกรรมการขาย',
    icon: NxI.calendarBlank,
    kpis: [
      DashKpi('meetings', 'นัดหมาย'),
      DashKpi('done', 'เสร็จแล้ว'),
      DashKpi('missed', 'พลาด'),
      DashKpi('upcoming', 'กำลังจะถึง'),
      DashKpi('connected', 'โทรติด'),
      DashKpi('connect_rate', 'อัตราโทรติด', fmt: DashFmt.rate),
    ],
    sections: [
      DashSection('trend', 'แนวโน้ม', kind: DashKind.trend, series: {'counts.done': 'เสร็จ', 'counts.missed': 'พลาด'}),
      DashSection('by_type', 'ตามประเภท'),
      DashSection('owners', 'ตามผู้รับผิดชอบ'),
    ],
  ),
  DashSpec(
    id: 'leaderboard',
    path: 'sales-dashboard/leaderboard',
    menuKey: 'sales-dash-leaderboard',
    title: 'อันดับทีมขาย',
    icon: NxI.medal,
    kpis: [
      DashKpi('won', 'ยอดปิดได้', fmt: DashFmt.baht, field: 'amount'),
      DashKpi('closed', 'อัตราชนะ', fmt: DashFmt.rate, field: 'rate'),
      DashKpi('ontime', 'ปิดตรงเวลา', fmt: DashFmt.rate, field: 'rate'),
      DashKpi('meetings', 'นัดหมาย', field: 'count'),
      DashKpi('calls', 'โทร', field: 'count'),
    ],
    sections: [
      DashSection('people', 'อันดับ', kind: DashKind.people, field: 'won_amount', baht: true),
    ],
  ),
];

/// Service dashboards (`/api/service-dashboard`).
const serviceDashboards = <DashSpec>[
  DashSpec(
    id: 'job',
    path: 'service-dashboard/job',
    menuKey: 'svc-dash-job',
    title: 'ผลงานงานบริการ',
    icon: NxI.wrench,
    kpis: [
      DashKpi('created', 'งานใหม่'),
      DashKpi('completed', 'เสร็จแล้ว'),
      DashKpi('ontime_pct', 'ตรงเวลา', fmt: DashFmt.rate),
      DashKpi('ftf_pct', 'แก้จบครั้งแรก', fmt: DashFmt.rate),
      DashKpi('backlog', 'ค้างอยู่'),
      DashKpi('overdue', 'เลยกำหนด'),
    ],
    sections: [
      DashSection('trend', 'แนวโน้ม', kind: DashKind.trend, series: {'created': 'ใหม่', 'completed': 'เสร็จ'}),
      DashSection('status_now', 'สถานะตอนนี้'),
      DashSection('due_risk', 'ความเสี่ยงเลยกำหนด'),
      DashSection('tech_completed', 'งานเสร็จตามช่าง', kind: DashKind.people, field: 'completed'),
    ],
  ),
  DashSpec(
    id: 'visit',
    path: 'service-dashboard/visit',
    menuKey: 'svc-dash-visit',
    title: 'การเข้าหน้างาน',
    icon: NxI.mapPin,
    mineParam: 'techs',
    kpis: [
      DashKpi('total', 'นัดเข้างาน'),
      DashKpi('completed', 'เสร็จแล้ว'),
      DashKpi('completion_pct', 'อัตราเสร็จ', fmt: DashFmt.rate),
      DashKpi('ontime_pct', 'ถึงตรงเวลา', fmt: DashFmt.rate),
      DashKpi('missed', 'พลาด'),
      DashKpi('on_site_now', 'อยู่หน้างานตอนนี้'),
    ],
    sections: [
      DashSection('trend', 'แนวโน้ม', kind: DashKind.trend, series: {'total': 'ทั้งหมด', 'completed': 'เสร็จ'}),
      DashSection('states', 'ตามสถานะ'),
      DashSection('arrival_tech', 'การเข้างานตามช่าง', kind: DashKind.people, field: 'n'),
    ],
  ),
  DashSpec(
    id: 'inspection',
    path: 'service-dashboard/inspection',
    menuKey: 'svc-dash-inspection',
    title: 'งานตรวจสอบ',
    icon: NxI.clipboardText,
    mineParam: 'inspectors',
    kpis: [
      DashKpi('done', 'ตรวจแล้ว'),
      DashKpi('pass_pct', 'ผ่าน', fmt: DashFmt.rate),
      DashKpi('ontime_pct', 'ตรงเวลา', fmt: DashFmt.rate),
      DashKpi('open', 'ค้างอยู่'),
      DashKpi('overdue', 'เลยกำหนด'),
    ],
    sections: [
      DashSection('trend', 'ผ่าน / ไม่ผ่าน', kind: DashKind.trend, series: {'pass': 'ผ่าน', 'fail': 'ไม่ผ่าน'}),
      DashSection('status', 'ตามสถานะ'),
      DashSection('inspectors', 'ตามผู้ตรวจ', kind: DashKind.people, field: 'pass'),
    ],
  ),
  DashSpec(
    id: 'technician',
    path: 'service-dashboard/technician',
    menuKey: 'svc-dash-technician',
    title: 'อันดับช่าง',
    icon: NxI.medal,
    mineParam: 'techs',
    kpis: [
      DashKpi('completed', 'งานเสร็จ'),
      DashKpi('ontime_pct', 'ตรงเวลา', fmt: DashFmt.rate),
      DashKpi('ftf_pct', 'แก้จบครั้งแรก', fmt: DashFmt.rate),
      DashKpi('visits', 'เข้าหน้างาน'),
      DashKpi('backlog', 'ค้างอยู่'),
    ],
    sections: [
      DashSection('people', 'อันดับ', kind: DashKind.people, field: 'score'),
    ],
  ),
  DashSpec(
    id: 'contract-asset',
    path: 'service-dashboard/contract-asset',
    menuKey: 'svc-dash-contract-asset',
    title: 'สัญญาและทรัพย์สิน',
    icon: NxI.shieldCheck,
    kpis: [
      DashKpi('active', 'สัญญาที่ใช้งาน'),
      DashKpi('due30', 'หมดใน 30 วัน'),
      DashKpi('lapsed', 'หมดอายุ'),
      DashKpi('uncovered', 'ทรัพย์สินไม่มีสัญญา'),
      DashKpi('pm_missing', 'ยังไม่มีแผน PM'),
    ],
    sections: [
      DashSection('status', 'ตามสถานะ'),
      DashSection('expiry', 'ใกล้หมดอายุ'),
      DashSection('asset_status', 'สถานะทรัพย์สิน'),
    ],
  ),
];
