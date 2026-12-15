import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    ...GlobalMaterialLocalizations.delegates,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('zh'),
    Locale('en')
  ];

  /// No description provided for @appTitle.
  ///
  /// In zh, this message translates to:
  /// **'Ledgerly'**
  String get appTitle;

  /// No description provided for @cancel.
  ///
  /// In zh, this message translates to:
  /// **'取消'**
  String get cancel;

  /// No description provided for @confirm.
  ///
  /// In zh, this message translates to:
  /// **'确认'**
  String get confirm;

  /// No description provided for @close.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get close;

  /// No description provided for @save.
  ///
  /// In zh, this message translates to:
  /// **'保存'**
  String get save;

  /// No description provided for @saving.
  ///
  /// In zh, this message translates to:
  /// **'保存中'**
  String get saving;

  /// No description provided for @savingEllipsis.
  ///
  /// In zh, this message translates to:
  /// **'保存中…'**
  String get savingEllipsis;

  /// No description provided for @retry.
  ///
  /// In zh, this message translates to:
  /// **'重试'**
  String get retry;

  /// No description provided for @create.
  ///
  /// In zh, this message translates to:
  /// **'创建'**
  String get create;

  /// No description provided for @edit.
  ///
  /// In zh, this message translates to:
  /// **'编辑'**
  String get edit;

  /// No description provided for @delete.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get delete;

  /// No description provided for @unknown.
  ///
  /// In zh, this message translates to:
  /// **'未知'**
  String get unknown;

  /// No description provided for @show.
  ///
  /// In zh, this message translates to:
  /// **'显示'**
  String get show;

  /// No description provided for @hide.
  ///
  /// In zh, this message translates to:
  /// **'隐藏'**
  String get hide;

  /// No description provided for @processing.
  ///
  /// In zh, this message translates to:
  /// **'处理中…'**
  String get processing;

  /// No description provided for @navFeed.
  ///
  /// In zh, this message translates to:
  /// **'流水'**
  String get navFeed;

  /// No description provided for @navAssets.
  ///
  /// In zh, this message translates to:
  /// **'资产'**
  String get navAssets;

  /// No description provided for @navReports.
  ///
  /// In zh, this message translates to:
  /// **'报表'**
  String get navReports;

  /// No description provided for @navMe.
  ///
  /// In zh, this message translates to:
  /// **'我的'**
  String get navMe;

  /// No description provided for @addTransaction.
  ///
  /// In zh, this message translates to:
  /// **'记一笔'**
  String get addTransaction;

  /// No description provided for @monthPickerLabel.
  ///
  /// In zh, this message translates to:
  /// **'{year}年 {month}月'**
  String monthPickerLabel(int year, int month);

  /// No description provided for @previousMonth.
  ///
  /// In zh, this message translates to:
  /// **'上个月'**
  String get previousMonth;

  /// No description provided for @nextMonth.
  ///
  /// In zh, this message translates to:
  /// **'下个月'**
  String get nextMonth;

  /// No description provided for @weekdayMon.
  ///
  /// In zh, this message translates to:
  /// **'周一'**
  String get weekdayMon;

  /// No description provided for @weekdayTue.
  ///
  /// In zh, this message translates to:
  /// **'周二'**
  String get weekdayTue;

  /// No description provided for @weekdayWed.
  ///
  /// In zh, this message translates to:
  /// **'周三'**
  String get weekdayWed;

  /// No description provided for @weekdayThu.
  ///
  /// In zh, this message translates to:
  /// **'周四'**
  String get weekdayThu;

  /// No description provided for @weekdayFri.
  ///
  /// In zh, this message translates to:
  /// **'周五'**
  String get weekdayFri;

  /// No description provided for @weekdaySat.
  ///
  /// In zh, this message translates to:
  /// **'周六'**
  String get weekdaySat;

  /// No description provided for @weekdaySun.
  ///
  /// In zh, this message translates to:
  /// **'周日'**
  String get weekdaySun;

  /// No description provided for @feedDayLabel.
  ///
  /// In zh, this message translates to:
  /// **'{month}月{day}日 {weekday}'**
  String feedDayLabel(int month, int day, String weekday);

  /// No description provided for @fullDateLabel.
  ///
  /// In zh, this message translates to:
  /// **'{year}年{month}月{day}日'**
  String fullDateLabel(int year, int month, int day);

  /// No description provided for @insightDailyDate.
  ///
  /// In zh, this message translates to:
  /// **'{year}年{month}月{day}日'**
  String insightDailyDate(int year, int month, int day);

  /// No description provided for @insightMonthlyDate.
  ///
  /// In zh, this message translates to:
  /// **'{year}年{month}月'**
  String insightMonthlyDate(int year, int month);

  /// No description provided for @trendChartLabel.
  ///
  /// In zh, this message translates to:
  /// **'{year}年{month}月每日收支趋势图'**
  String trendChartLabel(int year, int month);

  /// No description provided for @uncategorized.
  ///
  /// In zh, this message translates to:
  /// **'未分类'**
  String get uncategorized;

  /// No description provided for @accountCash.
  ///
  /// In zh, this message translates to:
  /// **'现金'**
  String get accountCash;

  /// No description provided for @accountBank.
  ///
  /// In zh, this message translates to:
  /// **'银行卡'**
  String get accountBank;

  /// No description provided for @accountTransfer.
  ///
  /// In zh, this message translates to:
  /// **'账户转账'**
  String get accountTransfer;

  /// No description provided for @accountOther.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get accountOther;

  /// No description provided for @categoryFood.
  ///
  /// In zh, this message translates to:
  /// **'餐饮'**
  String get categoryFood;

  /// No description provided for @categoryMeals.
  ///
  /// In zh, this message translates to:
  /// **'日常用餐'**
  String get categoryMeals;

  /// No description provided for @categoryDrinksSnacks.
  ///
  /// In zh, this message translates to:
  /// **'饮品零食'**
  String get categoryDrinksSnacks;

  /// No description provided for @categoryTransport.
  ///
  /// In zh, this message translates to:
  /// **'交通'**
  String get categoryTransport;

  /// No description provided for @categoryPublicTransport.
  ///
  /// In zh, this message translates to:
  /// **'公交地铁'**
  String get categoryPublicTransport;

  /// No description provided for @categoryTaxi.
  ///
  /// In zh, this message translates to:
  /// **'网约车'**
  String get categoryTaxi;

  /// No description provided for @categoryCarExpenses.
  ///
  /// In zh, this message translates to:
  /// **'驾车养车'**
  String get categoryCarExpenses;

  /// No description provided for @categoryShopping.
  ///
  /// In zh, this message translates to:
  /// **'购物'**
  String get categoryShopping;

  /// No description provided for @categoryDailyEssentials.
  ///
  /// In zh, this message translates to:
  /// **'日用百货'**
  String get categoryDailyEssentials;

  /// No description provided for @categoryClothing.
  ///
  /// In zh, this message translates to:
  /// **'服饰美妆'**
  String get categoryClothing;

  /// No description provided for @categoryElectronics.
  ///
  /// In zh, this message translates to:
  /// **'数码电器'**
  String get categoryElectronics;

  /// No description provided for @categoryHousing.
  ///
  /// In zh, this message translates to:
  /// **'居住'**
  String get categoryHousing;

  /// No description provided for @categoryRentMortgage.
  ///
  /// In zh, this message translates to:
  /// **'房租房贷'**
  String get categoryRentMortgage;

  /// No description provided for @categoryUtilities.
  ///
  /// In zh, this message translates to:
  /// **'水电燃气'**
  String get categoryUtilities;

  /// No description provided for @categoryPropertyServices.
  ///
  /// In zh, this message translates to:
  /// **'物业家政'**
  String get categoryPropertyServices;

  /// No description provided for @categoryLeisure.
  ///
  /// In zh, this message translates to:
  /// **'休闲'**
  String get categoryLeisure;

  /// No description provided for @categoryEntertainment.
  ///
  /// In zh, this message translates to:
  /// **'娱乐'**
  String get categoryEntertainment;

  /// No description provided for @categoryFitness.
  ///
  /// In zh, this message translates to:
  /// **'运动健身'**
  String get categoryFitness;

  /// No description provided for @categoryTravel.
  ///
  /// In zh, this message translates to:
  /// **'旅行'**
  String get categoryTravel;

  /// No description provided for @categoryHealthcare.
  ///
  /// In zh, this message translates to:
  /// **'医疗健康'**
  String get categoryHealthcare;

  /// No description provided for @categoryMedicalCare.
  ///
  /// In zh, this message translates to:
  /// **'看病就医'**
  String get categoryMedicalCare;

  /// No description provided for @categoryMedicine.
  ///
  /// In zh, this message translates to:
  /// **'药品保健'**
  String get categoryMedicine;

  /// No description provided for @categoryEducation.
  ///
  /// In zh, this message translates to:
  /// **'学习'**
  String get categoryEducation;

  /// No description provided for @categoryBooks.
  ///
  /// In zh, this message translates to:
  /// **'书籍'**
  String get categoryBooks;

  /// No description provided for @categoryCourses.
  ///
  /// In zh, this message translates to:
  /// **'课程培训'**
  String get categoryCourses;

  /// No description provided for @categoryOtherExpense.
  ///
  /// In zh, this message translates to:
  /// **'其他支出'**
  String get categoryOtherExpense;

  /// No description provided for @categorySalary.
  ///
  /// In zh, this message translates to:
  /// **'工资收入'**
  String get categorySalary;

  /// No description provided for @categoryBaseSalary.
  ///
  /// In zh, this message translates to:
  /// **'基本工资'**
  String get categoryBaseSalary;

  /// No description provided for @categoryBonus.
  ///
  /// In zh, this message translates to:
  /// **'奖金'**
  String get categoryBonus;

  /// No description provided for @categorySideIncome.
  ///
  /// In zh, this message translates to:
  /// **'副业收入'**
  String get categorySideIncome;

  /// No description provided for @categoryFreelance.
  ///
  /// In zh, this message translates to:
  /// **'自由职业'**
  String get categoryFreelance;

  /// No description provided for @categoryBusinessIncome.
  ///
  /// In zh, this message translates to:
  /// **'经营收入'**
  String get categoryBusinessIncome;

  /// No description provided for @categoryInvestmentIncome.
  ///
  /// In zh, this message translates to:
  /// **'投资收益'**
  String get categoryInvestmentIncome;

  /// No description provided for @categoryInterest.
  ///
  /// In zh, this message translates to:
  /// **'利息'**
  String get categoryInterest;

  /// No description provided for @categoryDividends.
  ///
  /// In zh, this message translates to:
  /// **'分红'**
  String get categoryDividends;

  /// No description provided for @categoryOtherIncome.
  ///
  /// In zh, this message translates to:
  /// **'其他收入'**
  String get categoryOtherIncome;

  /// No description provided for @assetAccounts.
  ///
  /// In zh, this message translates to:
  /// **'资产账户'**
  String get assetAccounts;

  /// No description provided for @accountsSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个账户 · 人民币 CNY'**
  String accountsSubtitle(int count);

  /// No description provided for @newAccount.
  ///
  /// In zh, this message translates to:
  /// **'新建账户'**
  String get newAccount;

  /// No description provided for @standardLedger.
  ///
  /// In zh, this message translates to:
  /// **'标准账本'**
  String get standardLedger;

  /// No description provided for @newBook.
  ///
  /// In zh, this message translates to:
  /// **'新建账本'**
  String get newBook;

  /// No description provided for @bookName.
  ///
  /// In zh, this message translates to:
  /// **'账本名称'**
  String get bookName;

  /// No description provided for @switchBook.
  ///
  /// In zh, this message translates to:
  /// **'切换账本'**
  String get switchBook;

  /// No description provided for @netWorth.
  ///
  /// In zh, this message translates to:
  /// **'净资产'**
  String get netWorth;

  /// No description provided for @accountDetails.
  ///
  /// In zh, this message translates to:
  /// **'账户明细'**
  String get accountDetails;

  /// No description provided for @totalWithAmount.
  ///
  /// In zh, this message translates to:
  /// **'合计 {amount}'**
  String totalWithAmount(String amount);

  /// No description provided for @noAssetAccounts.
  ///
  /// In zh, this message translates to:
  /// **'还没有资产账户'**
  String get noAssetAccounts;

  /// No description provided for @noAssetAccountsHint.
  ///
  /// In zh, this message translates to:
  /// **'新建现金、银行卡或其他资产账户。'**
  String get noAssetAccountsHint;

  /// No description provided for @accountsLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'账户加载失败：{error}'**
  String accountsLoadFailed(String error);

  /// No description provided for @newAccountName.
  ///
  /// In zh, this message translates to:
  /// **'新账户'**
  String get newAccountName;

  /// No description provided for @newAssetAccount.
  ///
  /// In zh, this message translates to:
  /// **'新建资产账户'**
  String get newAssetAccount;

  /// No description provided for @accountName.
  ///
  /// In zh, this message translates to:
  /// **'账户名称'**
  String get accountName;

  /// No description provided for @liabilityAccount.
  ///
  /// In zh, this message translates to:
  /// **'负债账户'**
  String get liabilityAccount;

  /// No description provided for @assetAccount.
  ///
  /// In zh, this message translates to:
  /// **'资产账户'**
  String get assetAccount;

  /// No description provided for @allTransactions.
  ///
  /// In zh, this message translates to:
  /// **'全部流水'**
  String get allTransactions;

  /// No description provided for @monthlyFeedStats.
  ///
  /// In zh, this message translates to:
  /// **'本月流水统计'**
  String get monthlyFeedStats;

  /// No description provided for @feedLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'流水加载失败：{error}'**
  String feedLoadFailed(String error);

  /// No description provided for @insightLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'分析加载失败：{error}'**
  String insightLoadFailed(String error);

  /// No description provided for @emptyMonthTitle.
  ///
  /// In zh, this message translates to:
  /// **'这个月还没有流水'**
  String get emptyMonthTitle;

  /// No description provided for @emptyMonthMessage.
  ///
  /// In zh, this message translates to:
  /// **'点击底部的 +，记下第一笔收支。'**
  String get emptyMonthMessage;

  /// No description provided for @dayNet.
  ///
  /// In zh, this message translates to:
  /// **'当日净额'**
  String get dayNet;

  /// No description provided for @deleteTransaction.
  ///
  /// In zh, this message translates to:
  /// **'删除流水'**
  String get deleteTransaction;

  /// No description provided for @monthlyInsightEntryTitle.
  ///
  /// In zh, this message translates to:
  /// **'每月分析'**
  String get monthlyInsightEntryTitle;

  /// No description provided for @monthlyInsightEntrySubtitle.
  ///
  /// In zh, this message translates to:
  /// **'在报表页查看所选月份的 AI 月报'**
  String get monthlyInsightEntrySubtitle;

  /// No description provided for @reportsTitle.
  ///
  /// In zh, this message translates to:
  /// **'报表'**
  String get reportsTitle;

  /// No description provided for @reportsSummarySection.
  ///
  /// In zh, this message translates to:
  /// **'本月概览'**
  String get reportsSummarySection;

  /// No description provided for @reportsTrendSection.
  ///
  /// In zh, this message translates to:
  /// **'近 6 个月趋势'**
  String get reportsTrendSection;

  /// No description provided for @reportsBudgetSection.
  ///
  /// In zh, this message translates to:
  /// **'预算'**
  String get reportsBudgetSection;

  /// No description provided for @reportsBudgetEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'该周期暂无预算'**
  String get reportsBudgetEmptyTitle;

  /// No description provided for @reportsBudgetEmptyAction.
  ///
  /// In zh, this message translates to:
  /// **'去设置预算'**
  String get reportsBudgetEmptyAction;

  /// No description provided for @reportsHeroIncome.
  ///
  /// In zh, this message translates to:
  /// **'入账'**
  String get reportsHeroIncome;

  /// No description provided for @reportsHeroExpense.
  ///
  /// In zh, this message translates to:
  /// **'支出'**
  String get reportsHeroExpense;

  /// No description provided for @reportsHeroNet.
  ///
  /// In zh, this message translates to:
  /// **'结余'**
  String get reportsHeroNet;

  /// No description provided for @reportsHeroBudgetLeft.
  ///
  /// In zh, this message translates to:
  /// **'预算剩'**
  String get reportsHeroBudgetLeft;

  /// No description provided for @reportsHeroBudgetUnset.
  ///
  /// In zh, this message translates to:
  /// **'未设置'**
  String get reportsHeroBudgetUnset;

  /// No description provided for @budgetCreated.
  ///
  /// In zh, this message translates to:
  /// **'已添加预算'**
  String get budgetCreated;

  /// No description provided for @budgetDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已删除预算'**
  String get budgetDeleted;

  /// No description provided for @reportsIncome.
  ///
  /// In zh, this message translates to:
  /// **'收入'**
  String get reportsIncome;

  /// No description provided for @reportsExpense.
  ///
  /// In zh, this message translates to:
  /// **'支出'**
  String get reportsExpense;

  /// No description provided for @reportsNet.
  ///
  /// In zh, this message translates to:
  /// **'净额'**
  String get reportsNet;

  /// No description provided for @reportsBaseCurrency.
  ///
  /// In zh, this message translates to:
  /// **'基础货币'**
  String get reportsBaseCurrency;

  /// No description provided for @reportsUpdatedAgo.
  ///
  /// In zh, this message translates to:
  /// **'{time}前更新'**
  String reportsUpdatedAgo(Object time);

  /// No description provided for @reportsUpdatedJustNow.
  ///
  /// In zh, this message translates to:
  /// **'刚刚更新'**
  String get reportsUpdatedJustNow;

  /// No description provided for @reportsCategories.
  ///
  /// In zh, this message translates to:
  /// **'主要分类'**
  String get reportsCategories;

  /// No description provided for @reportsNoBudgets.
  ///
  /// In zh, this message translates to:
  /// **'尚未配置预算。'**
  String get reportsNoBudgets;

  /// No description provided for @reportsPrevMonth.
  ///
  /// In zh, this message translates to:
  /// **'上一月'**
  String get reportsPrevMonth;

  /// No description provided for @reportsNextMonth.
  ///
  /// In zh, this message translates to:
  /// **'下一月'**
  String get reportsNextMonth;

  /// No description provided for @reportsRefresh.
  ///
  /// In zh, this message translates to:
  /// **'刷新'**
  String get reportsRefresh;

  /// No description provided for @aiInsightCardTitle.
  ///
  /// In zh, this message translates to:
  /// **'AI 总结'**
  String get aiInsightCardTitle;

  /// No description provided for @aiInsightHighlights.
  ///
  /// In zh, this message translates to:
  /// **'重点'**
  String get aiInsightHighlights;

  /// No description provided for @aiInsightAdvice.
  ///
  /// In zh, this message translates to:
  /// **'建议'**
  String get aiInsightAdvice;

  /// No description provided for @aiInsightRegenerate.
  ///
  /// In zh, this message translates to:
  /// **'重新生成'**
  String get aiInsightRegenerate;

  /// No description provided for @aiInsightStale.
  ///
  /// In zh, this message translates to:
  /// **'数据已变更 — 请重新生成'**
  String get aiInsightStale;

  /// No description provided for @aiInsightUnconfigured.
  ///
  /// In zh, this message translates to:
  /// **'接入 AI 服务即可生成本月洞察。'**
  String get aiInsightUnconfigured;

  /// No description provided for @aiInsightUnconfiguredDesc.
  ///
  /// In zh, this message translates to:
  /// **'我们将按月分析你的收入、支出和分类情况。'**
  String get aiInsightUnconfiguredDesc;

  /// No description provided for @aiInsightConfigure.
  ///
  /// In zh, this message translates to:
  /// **'去配置'**
  String get aiInsightConfigure;

  /// No description provided for @aiInsightEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无可总结的内容。'**
  String get aiInsightEmpty;

  /// No description provided for @aiInsightEmptyDesc.
  ///
  /// In zh, this message translates to:
  /// **'本月记几笔交易后，摘要会显示在这里。'**
  String get aiInsightEmptyDesc;

  /// No description provided for @aiInsightPeriodMenu.
  ///
  /// In zh, this message translates to:
  /// **'周期'**
  String get aiInsightPeriodMenu;

  /// No description provided for @aiInsightPeriodMonth.
  ///
  /// In zh, this message translates to:
  /// **'本月'**
  String get aiInsightPeriodMonth;

  /// No description provided for @reportsAllCategories.
  ///
  /// In zh, this message translates to:
  /// **'全部类别（{count}）'**
  String reportsAllCategories(Object count);

  /// No description provided for @reportsNoCategories.
  ///
  /// In zh, this message translates to:
  /// **'没有匹配的类别。'**
  String get reportsNoCategories;

  /// No description provided for @reportsSearchHint.
  ///
  /// In zh, this message translates to:
  /// **'搜索类别'**
  String get reportsSearchHint;

  /// No description provided for @reportsRangeTitle.
  ///
  /// In zh, this message translates to:
  /// **'时间范围'**
  String get reportsRangeTitle;

  /// No description provided for @reportsRangeMonth.
  ///
  /// In zh, this message translates to:
  /// **'本月'**
  String get reportsRangeMonth;

  /// No description provided for @reportsRangeLast3.
  ///
  /// In zh, this message translates to:
  /// **'最近 3 个月'**
  String get reportsRangeLast3;

  /// No description provided for @reportsRangeLast6.
  ///
  /// In zh, this message translates to:
  /// **'最近 6 个月'**
  String get reportsRangeLast6;

  /// No description provided for @reportsRangeLast7.
  ///
  /// In zh, this message translates to:
  /// **'最近 7 天'**
  String get reportsRangeLast7;

  /// No description provided for @reportsRangeLast30.
  ///
  /// In zh, this message translates to:
  /// **'最近 30 天'**
  String get reportsRangeLast30;

  /// No description provided for @reportsRangeLast90.
  ///
  /// In zh, this message translates to:
  /// **'最近 90 天'**
  String get reportsRangeLast90;

  /// No description provided for @reportsRangeYear.
  ///
  /// In zh, this message translates to:
  /// **'今年'**
  String get reportsRangeYear;

  /// No description provided for @reportsRangeCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义范围'**
  String get reportsRangeCustom;

  /// No description provided for @reportsRangeStart.
  ///
  /// In zh, this message translates to:
  /// **'起始'**
  String get reportsRangeStart;

  /// No description provided for @reportsRangeEnd.
  ///
  /// In zh, this message translates to:
  /// **'结束'**
  String get reportsRangeEnd;

  /// No description provided for @reportsExport.
  ///
  /// In zh, this message translates to:
  /// **'导出与分享'**
  String get reportsExport;

  /// No description provided for @reportsExportCsv.
  ///
  /// In zh, this message translates to:
  /// **'导出 CSV'**
  String get reportsExportCsv;

  /// No description provided for @reportsShare.
  ///
  /// In zh, this message translates to:
  /// **'分享摘要'**
  String get reportsShare;

  /// No description provided for @reportsExportNoData.
  ///
  /// In zh, this message translates to:
  /// **'暂无数据可导出。'**
  String get reportsExportNoData;

  /// No description provided for @reportsExportCsvDone.
  ///
  /// In zh, this message translates to:
  /// **'CSV 导出成功。'**
  String get reportsExportCsvDone;

  /// No description provided for @reportsExportCsvError.
  ///
  /// In zh, this message translates to:
  /// **'导出失败'**
  String get reportsExportCsvError;

  /// No description provided for @reportsTrendJumpToMonth.
  ///
  /// In zh, this message translates to:
  /// **'跳转到该月'**
  String get reportsTrendJumpToMonth;

  /// No description provided for @commonCancel.
  ///
  /// In zh, this message translates to:
  /// **'取消'**
  String get commonCancel;

  /// No description provided for @commonConfirm.
  ///
  /// In zh, this message translates to:
  /// **'确认'**
  String get commonConfirm;

  /// No description provided for @commonRetry.
  ///
  /// In zh, this message translates to:
  /// **'重试'**
  String get commonRetry;

  /// No description provided for @localShort.
  ///
  /// In zh, this message translates to:
  /// **'本地'**
  String get localShort;

  /// No description provided for @syncedShort.
  ///
  /// In zh, this message translates to:
  /// **'已同步'**
  String get syncedShort;

  /// No description provided for @refreshRemoteSummary.
  ///
  /// In zh, this message translates to:
  /// **'刷新服务端汇总'**
  String get refreshRemoteSummary;

  /// No description provided for @monthlyFlowStats.
  ///
  /// In zh, this message translates to:
  /// **'本月收支统计'**
  String get monthlyFlowStats;

  /// No description provided for @incomeSources.
  ///
  /// In zh, this message translates to:
  /// **'收入来源'**
  String get incomeSources;

  /// No description provided for @noIncomeThisMonth.
  ///
  /// In zh, this message translates to:
  /// **'本月暂无收入'**
  String get noIncomeThisMonth;

  /// No description provided for @expenseBreakdown.
  ///
  /// In zh, this message translates to:
  /// **'支出分布'**
  String get expenseBreakdown;

  /// No description provided for @noExpenseThisMonth.
  ///
  /// In zh, this message translates to:
  /// **'本月暂无支出'**
  String get noExpenseThisMonth;

  /// No description provided for @monthlyTrend.
  ///
  /// In zh, this message translates to:
  /// **'月度趋势'**
  String get monthlyTrend;

  /// No description provided for @transactionCountLabel.
  ///
  /// In zh, this message translates to:
  /// **'{count} 笔'**
  String transactionCountLabel(int count);

  /// No description provided for @rankingTrailing.
  ///
  /// In zh, this message translates to:
  /// **'{count} 笔 · {amount}'**
  String rankingTrailing(int count, String amount);

  /// No description provided for @cloudCheck.
  ///
  /// In zh, this message translates to:
  /// **'云端校验'**
  String get cloudCheck;

  /// No description provided for @remoteNet.
  ///
  /// In zh, this message translates to:
  /// **'服务端净额 {net} · {currency}'**
  String remoteNet(String net, String currency);

  /// No description provided for @reportsLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'报表加载失败：{error}'**
  String reportsLoadFailed(String error);

  /// No description provided for @thisMonthBalance.
  ///
  /// In zh, this message translates to:
  /// **'本月结余'**
  String get thisMonthBalance;

  /// No description provided for @incomeAmount.
  ///
  /// In zh, this message translates to:
  /// **'收入 {amount}'**
  String incomeAmount(String amount);

  /// No description provided for @expenseAmount.
  ///
  /// In zh, this message translates to:
  /// **'支出 {amount}'**
  String expenseAmount(String amount);

  /// No description provided for @income.
  ///
  /// In zh, this message translates to:
  /// **'收入'**
  String get income;

  /// No description provided for @expense.
  ///
  /// In zh, this message translates to:
  /// **'支出'**
  String get expense;

  /// No description provided for @transfer.
  ///
  /// In zh, this message translates to:
  /// **'转账'**
  String get transfer;

  /// No description provided for @insightKindDaily.
  ///
  /// In zh, this message translates to:
  /// **'日分析'**
  String get insightKindDaily;

  /// No description provided for @insightKindMonthly.
  ///
  /// In zh, this message translates to:
  /// **'月报'**
  String get insightKindMonthly;

  /// No description provided for @aiInsightTitleWithPeriod.
  ///
  /// In zh, this message translates to:
  /// **'AI {kind} · {period}'**
  String aiInsightTitleWithPeriod(String kind, String period);

  /// No description provided for @aiInsightTitleKindOnly.
  ///
  /// In zh, this message translates to:
  /// **'AI {kind}'**
  String aiInsightTitleKindOnly(String kind);

  /// No description provided for @goConfigure.
  ///
  /// In zh, this message translates to:
  /// **'去配置'**
  String get goConfigure;

  /// No description provided for @insightExpand.
  ///
  /// In zh, this message translates to:
  /// **'展开分析'**
  String get insightExpand;

  /// No description provided for @insightCollapse.
  ///
  /// In zh, this message translates to:
  /// **'收起分析'**
  String get insightCollapse;

  /// No description provided for @regenerate.
  ///
  /// In zh, this message translates to:
  /// **'重新生成'**
  String get regenerate;

  /// No description provided for @generate.
  ///
  /// In zh, this message translates to:
  /// **'生成'**
  String get generate;

  /// No description provided for @insightUnconfiguredDaily.
  ///
  /// In zh, this message translates to:
  /// **'配置模型供应商和 API Key 后，可在流水里生成每日消费总结。当天和昨天会自动补齐，往日需点生成。当前接入的文本模型不支持语音转文字。'**
  String get insightUnconfiguredDaily;

  /// No description provided for @insightUnconfiguredMonthly.
  ///
  /// In zh, this message translates to:
  /// **'配置模型供应商和 API Key 后，可自动生成所选月份的消费月报，并在新月补齐上月月报。当前接入的文本模型不支持语音转文字。'**
  String get insightUnconfiguredMonthly;

  /// No description provided for @insightNotGenerated.
  ///
  /// In zh, this message translates to:
  /// **'尚未生成分析'**
  String get insightNotGenerated;

  /// No description provided for @insightGenerating.
  ///
  /// In zh, this message translates to:
  /// **'正在生成分析…'**
  String get insightGenerating;

  /// No description provided for @insightEmptyDaily.
  ///
  /// In zh, this message translates to:
  /// **'当日暂无消费'**
  String get insightEmptyDaily;

  /// No description provided for @insightEmptyMonthly.
  ///
  /// In zh, this message translates to:
  /// **'当月暂无消费'**
  String get insightEmptyMonthly;

  /// No description provided for @insightEmptyNoModel.
  ///
  /// In zh, this message translates to:
  /// **'暂无消费，未调用模型。'**
  String get insightEmptyNoModel;

  /// No description provided for @insightFailed.
  ///
  /// In zh, this message translates to:
  /// **'分析失败'**
  String get insightFailed;

  /// No description provided for @insightStale.
  ///
  /// In zh, this message translates to:
  /// **'账目已更新，可重新生成。'**
  String get insightStale;

  /// No description provided for @insightFallbackHeadline.
  ///
  /// In zh, this message translates to:
  /// **'消费总结'**
  String get insightFallbackHeadline;

  /// No description provided for @tokenUsage.
  ///
  /// In zh, this message translates to:
  /// **'{model} · 入 {prompt} / 出 {completion} tokens'**
  String tokenUsage(String model, String prompt, String completion);

  /// No description provided for @aiSettingsTitle.
  ///
  /// In zh, this message translates to:
  /// **'智能分析'**
  String get aiSettingsTitle;

  /// No description provided for @modelService.
  ///
  /// In zh, this message translates to:
  /// **'模型服务'**
  String get modelService;

  /// No description provided for @provider.
  ///
  /// In zh, this message translates to:
  /// **'供应商'**
  String get provider;

  /// No description provided for @aiProviderCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义兼容接口'**
  String get aiProviderCustom;

  /// No description provided for @model.
  ///
  /// In zh, this message translates to:
  /// **'模型'**
  String get model;

  /// No description provided for @custom.
  ///
  /// In zh, this message translates to:
  /// **'自定义'**
  String get custom;

  /// No description provided for @customModelId.
  ///
  /// In zh, this message translates to:
  /// **'自定义模型 ID'**
  String get customModelId;

  /// No description provided for @autoGenerateInsights.
  ///
  /// In zh, this message translates to:
  /// **'自动生成分析'**
  String get autoGenerateInsights;

  /// No description provided for @autoGenerateInsightsSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'打开应用时补齐今日、昨日和上月总结。往日流水需点生成。'**
  String get autoGenerateInsightsSubtitle;

  /// No description provided for @aiPromptPreset.
  ///
  /// In zh, this message translates to:
  /// **'系统提示词'**
  String get aiPromptPreset;

  /// No description provided for @aiPromptPresetBalanced.
  ///
  /// In zh, this message translates to:
  /// **'均衡总结'**
  String get aiPromptPresetBalanced;

  /// No description provided for @aiPromptPresetFrugal.
  ///
  /// In zh, this message translates to:
  /// **'节约教练'**
  String get aiPromptPresetFrugal;

  /// No description provided for @aiPromptPresetReview.
  ///
  /// In zh, this message translates to:
  /// **'复盘助手'**
  String get aiPromptPresetReview;

  /// No description provided for @aiPromptPresetConcise.
  ///
  /// In zh, this message translates to:
  /// **'极简结论'**
  String get aiPromptPresetConcise;

  /// No description provided for @aiPromptPresetCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义'**
  String get aiPromptPresetCustom;

  /// No description provided for @aiPromptPresetBalancedSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'总结结构、异常大额，并给一句可执行建议。'**
  String get aiPromptPresetBalancedSubtitle;

  /// No description provided for @aiPromptPresetFrugalSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'优先找可砍或可延后的支出，语气直接。'**
  String get aiPromptPresetFrugalSubtitle;

  /// No description provided for @aiPromptPresetReviewSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'先事实后判断，标出占比最高和最异常的一笔。'**
  String get aiPromptPresetReviewSubtitle;

  /// No description provided for @aiPromptPresetConciseSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'标题更短，只保留最重要的三条事实和一条建议。'**
  String get aiPromptPresetConciseSubtitle;

  /// No description provided for @aiPromptPresetCustomSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'使用你自己的系统提示词。仍会要求模型只输出 JSON。'**
  String get aiPromptPresetCustomSubtitle;

  /// No description provided for @aiChatModeTitle.
  ///
  /// In zh, this message translates to:
  /// **'对话写入权限'**
  String get aiChatModeTitle;

  /// No description provided for @aiChatModeConfirm.
  ///
  /// In zh, this message translates to:
  /// **'每次确认'**
  String get aiChatModeConfirm;

  /// No description provided for @aiChatModeAutonomous.
  ///
  /// In zh, this message translates to:
  /// **'完全自主'**
  String get aiChatModeAutonomous;

  /// No description provided for @aiChatModeConfirmSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'AI 只生成预览，由你点击计划卡确认后写入。'**
  String get aiChatModeConfirmSubtitle;

  /// No description provided for @aiChatModeAutonomousSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'AI 在本地校验通过后直接执行新增或修改，删除仍需计划卡确认。'**
  String get aiChatModeAutonomousSubtitle;

  /// No description provided for @aiChatModeEnableTitle.
  ///
  /// In zh, this message translates to:
  /// **'开启完全自主模式？'**
  String get aiChatModeEnableTitle;

  /// No description provided for @aiChatModeEnableBody.
  ///
  /// In zh, this message translates to:
  /// **'AI 会直接新增或修改当前账本的交易、预算、分类或账户；删除仍逐项确认。客户端会重新校验账本、金额、版本和事务。'**
  String get aiChatModeEnableBody;

  /// No description provided for @aiChatModeWarning.
  ///
  /// In zh, this message translates to:
  /// **'自主模式会直接写账本；删除仍保留计划卡确认。目标不明确或本地校验失败时会停下来。'**
  String get aiChatModeWarning;

  /// No description provided for @aiChatAutonomousActive.
  ///
  /// In zh, this message translates to:
  /// **'完全自主模式已开启'**
  String get aiChatAutonomousActive;

  /// No description provided for @aiChatAutonomousPause.
  ///
  /// In zh, this message translates to:
  /// **'暂停自动执行'**
  String get aiChatAutonomousPause;

  /// No description provided for @aiChatAutoExecutedTitle.
  ///
  /// In zh, this message translates to:
  /// **'已自动执行'**
  String get aiChatAutoExecutedTitle;

  /// No description provided for @aiCustomSystemPrompt.
  ///
  /// In zh, this message translates to:
  /// **'自定义系统提示词'**
  String get aiCustomSystemPrompt;

  /// No description provided for @aiCustomSystemPromptHint.
  ///
  /// In zh, this message translates to:
  /// **'例如：用更口语的方式总结消费，并提醒是否超出日常节奏。'**
  String get aiCustomSystemPromptHint;

  /// No description provided for @testingConnection.
  ///
  /// In zh, this message translates to:
  /// **'测试中…'**
  String get testingConnection;

  /// No description provided for @testConnection.
  ///
  /// In zh, this message translates to:
  /// **'测试连接'**
  String get testConnection;

  /// No description provided for @capabilitiesAndUsage.
  ///
  /// In zh, this message translates to:
  /// **'能力与用量'**
  String get capabilitiesAndUsage;

  /// No description provided for @aiSavedLocally.
  ///
  /// In zh, this message translates to:
  /// **'已保存。密钥只留在本机，不会同步到账本服务。'**
  String get aiSavedLocally;

  /// No description provided for @saveFailed.
  ///
  /// In zh, this message translates to:
  /// **'保存失败：{error}'**
  String saveFailed(String error);

  /// No description provided for @enterApiKeyFirst.
  ///
  /// In zh, this message translates to:
  /// **'请先填写 API Key。'**
  String get enterApiKeyFirst;

  /// No description provided for @connectionSuccess.
  ///
  /// In zh, this message translates to:
  /// **'连接成功。'**
  String get connectionSuccess;

  /// No description provided for @aiCapabilityProtocol.
  ///
  /// In zh, this message translates to:
  /// **'当前走 OpenAI 兼容的 Chat Completions。分析模型不能语音转文字。分析会把分类、金额和备注发送到你配置的端点。'**
  String get aiCapabilityProtocol;

  /// No description provided for @aiCapabilityOpencode.
  ///
  /// In zh, this message translates to:
  /// **'OpenCode 使用 Zen Go 网关 https://opencode.ai/zen/go/v1。客户端会发送稳定的 x-opencode-session，并按模型选择 chat/completions、messages 或 responses。网页浏览器会拦截跨域请求，测试连接在网页里会失败；请保存后用 App。'**
  String get aiCapabilityOpencode;

  /// No description provided for @aiCapabilityUsage.
  ///
  /// In zh, this message translates to:
  /// **'第一期不做累计用量看板，{hint}分析卡片会显示最近一次调用的 token。'**
  String aiCapabilityUsage(String hint);

  /// No description provided for @aiUsageHintDeepseek.
  ///
  /// In zh, this message translates to:
  /// **'余额请到 DeepSeek 控制台查看。'**
  String get aiUsageHintDeepseek;

  /// No description provided for @aiUsageHintOpencode.
  ///
  /// In zh, this message translates to:
  /// **'密钥和余额请到 OpenCode 控制台查看。网页浏览器无法直连该接口（无 CORS），请在 App 中使用。'**
  String get aiUsageHintOpencode;

  /// No description provided for @aiUsageHintCustom.
  ///
  /// In zh, this message translates to:
  /// **'用量请到你使用的供应商控制台查看。'**
  String get aiUsageHintCustom;

  /// No description provided for @invalidHttpUrl.
  ///
  /// In zh, this message translates to:
  /// **'请输入 http(s) 地址'**
  String get invalidHttpUrl;

  /// No description provided for @urlMustNotIncludeCredentials.
  ///
  /// In zh, this message translates to:
  /// **'地址不能包含账号密码'**
  String get urlMustNotIncludeCredentials;

  /// No description provided for @cannotSaveApiKey.
  ///
  /// In zh, this message translates to:
  /// **'无法保存 API Key。'**
  String get cannotSaveApiKey;

  /// No description provided for @cannotSaveModelSettings.
  ///
  /// In zh, this message translates to:
  /// **'无法保存模型设置。'**
  String get cannotSaveModelSettings;

  /// No description provided for @modelReturnedEmpty.
  ///
  /// In zh, this message translates to:
  /// **'模型没有返回可用内容。'**
  String get modelReturnedEmpty;

  /// No description provided for @invalidApiKey.
  ///
  /// In zh, this message translates to:
  /// **'API Key 无效，请检查设置。'**
  String get invalidApiKey;

  /// No description provided for @modelBalanceLow.
  ///
  /// In zh, this message translates to:
  /// **'模型账户余额不足。'**
  String get modelBalanceLow;

  /// No description provided for @tooManyRequests.
  ///
  /// In zh, this message translates to:
  /// **'请求过于频繁，请稍后再试。'**
  String get tooManyRequests;

  /// No description provided for @corsBlockedOpencode.
  ///
  /// In zh, this message translates to:
  /// **'浏览器拦截了跨域请求。OpenCode 官方接口不允许网页直连，请保存后在 App 中使用，或改用带 CORS 的兼容网关。'**
  String get corsBlockedOpencode;

  /// No description provided for @cannotReachModelWeb.
  ///
  /// In zh, this message translates to:
  /// **'无法连接模型服务。网页端可能被跨域拦截，请改用 App 或兼容端点。'**
  String get cannotReachModelWeb;

  /// No description provided for @cannotReachModel.
  ///
  /// In zh, this message translates to:
  /// **'无法连接模型服务，请检查网络和 Base URL。'**
  String get cannotReachModel;

  /// No description provided for @modelTimeout.
  ///
  /// In zh, this message translates to:
  /// **'模型服务超时，请稍后重试。'**
  String get modelTimeout;

  /// No description provided for @modelCallFailed.
  ///
  /// In zh, this message translates to:
  /// **'模型调用失败。'**
  String get modelCallFailed;

  /// No description provided for @modelCallFailedWithStatus.
  ///
  /// In zh, this message translates to:
  /// **'模型调用失败（{status}）。'**
  String modelCallFailedWithStatus(int status);

  /// No description provided for @settingsTitle.
  ///
  /// In zh, this message translates to:
  /// **'设置'**
  String get settingsTitle;

  /// No description provided for @settingsSubtitleLocal.
  ///
  /// In zh, this message translates to:
  /// **'本地模式 · 数据保存在当前设备'**
  String get settingsSubtitleLocal;

  /// No description provided for @settingsSubtitleRemote.
  ///
  /// In zh, this message translates to:
  /// **'已连接服务 · 自动同步账本数据'**
  String get settingsSubtitleRemote;

  /// No description provided for @dataAndSync.
  ///
  /// In zh, this message translates to:
  /// **'数据与同步'**
  String get dataAndSync;

  /// No description provided for @apiService.
  ///
  /// In zh, this message translates to:
  /// **'API 服务'**
  String get apiService;

  /// No description provided for @syncCenter.
  ///
  /// In zh, this message translates to:
  /// **'同步中心'**
  String get syncCenter;

  /// No description provided for @syncCenterSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'查看待同步与最近状态'**
  String get syncCenterSubtitle;

  /// No description provided for @syncStatusReady.
  ///
  /// In zh, this message translates to:
  /// **'已同步'**
  String get syncStatusReady;

  /// No description provided for @syncStatusPending.
  ///
  /// In zh, this message translates to:
  /// **'同步中…'**
  String get syncStatusPending;

  /// No description provided for @syncStatusError.
  ///
  /// In zh, this message translates to:
  /// **'同步异常'**
  String get syncStatusError;

  /// No description provided for @syncRemoteBook.
  ///
  /// In zh, this message translates to:
  /// **'云端账本'**
  String get syncRemoteBook;

  /// No description provided for @syncCursorLabel.
  ///
  /// In zh, this message translates to:
  /// **'同步游标'**
  String get syncCursorLabel;

  /// No description provided for @syncPendingLabel.
  ///
  /// In zh, this message translates to:
  /// **'待上传变更'**
  String get syncPendingLabel;

  /// No description provided for @syncPendingCount.
  ///
  /// In zh, this message translates to:
  /// **'{count, plural, =0{无待上传} =1{1 项待上传} other{{count} 项待上传}}'**
  String syncPendingCount(num count);

  /// No description provided for @syncLastError.
  ///
  /// In zh, this message translates to:
  /// **'上次错误'**
  String get syncLastError;

  /// No description provided for @syncInProgress.
  ///
  /// In zh, this message translates to:
  /// **'正在同步…'**
  String get syncInProgress;

  /// No description provided for @conflicts.
  ///
  /// In zh, this message translates to:
  /// **'冲突处理'**
  String get conflicts;

  /// No description provided for @conflictEntityHint.
  ///
  /// In zh, this message translates to:
  /// **'交易'**
  String get conflictEntityHint;

  /// No description provided for @conflictResolveRemoteHint.
  ///
  /// In zh, this message translates to:
  /// **'放弃本地修改，使用云端版本'**
  String get conflictResolveRemoteHint;

  /// No description provided for @conflictResolveLocalHint.
  ///
  /// In zh, this message translates to:
  /// **'保留本地修改，并推送到云端'**
  String get conflictResolveLocalHint;

  /// No description provided for @conflictResolved.
  ///
  /// In zh, this message translates to:
  /// **'冲突已处理'**
  String get conflictResolved;

  /// No description provided for @conflictRemoteVersion.
  ///
  /// In zh, this message translates to:
  /// **'云端版本 {version}'**
  String conflictRemoteVersion(Object version);

  /// No description provided for @exportCsv.
  ///
  /// In zh, this message translates to:
  /// **'导出 CSV'**
  String get exportCsv;

  /// No description provided for @exportCsvSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'备份当前账本数据'**
  String get exportCsvSubtitle;

  /// No description provided for @ledgerSection.
  ///
  /// In zh, this message translates to:
  /// **'账本'**
  String get ledgerSection;

  /// No description provided for @categoryManagement.
  ///
  /// In zh, this message translates to:
  /// **'分类管理'**
  String get categoryManagement;

  /// No description provided for @categoryManagementSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'维护支出与收入分类'**
  String get categoryManagementSubtitle;

  /// No description provided for @budgetTargets.
  ///
  /// In zh, this message translates to:
  /// **'预算目标'**
  String get budgetTargets;

  /// No description provided for @budgetTargetsSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'设置每月支出上限与进度'**
  String get budgetTargetsSubtitle;

  /// No description provided for @smartInsights.
  ///
  /// In zh, this message translates to:
  /// **'智能分析'**
  String get smartInsights;

  /// No description provided for @aiSpendInsights.
  ///
  /// In zh, this message translates to:
  /// **'AI 消费总结'**
  String get aiSpendInsights;

  /// No description provided for @aiSpendInsightsSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'供应商、密钥、模型、提示词与自动分析'**
  String get aiSpendInsightsSubtitle;

  /// No description provided for @accountSection.
  ///
  /// In zh, this message translates to:
  /// **'账户'**
  String get accountSection;

  /// No description provided for @logOut.
  ///
  /// In zh, this message translates to:
  /// **'退出登录'**
  String get logOut;

  /// No description provided for @switchToLocalTitle.
  ///
  /// In zh, this message translates to:
  /// **'改为仅本地存储？'**
  String get switchToLocalTitle;

  /// No description provided for @connectApiTitle.
  ///
  /// In zh, this message translates to:
  /// **'连接 API 服务？'**
  String get connectApiTitle;

  /// No description provided for @switchApiTitle.
  ///
  /// In zh, this message translates to:
  /// **'切换 API 服务？'**
  String get switchApiTitle;

  /// No description provided for @switchToLocalBody.
  ///
  /// In zh, this message translates to:
  /// **'远端登录会退出，本机账本数据会保留。'**
  String get switchToLocalBody;

  /// No description provided for @connectApiBody.
  ///
  /// In zh, this message translates to:
  /// **'连接后需要登录服务，本机账本数据会保留。'**
  String get connectApiBody;

  /// No description provided for @localOnlyStorage.
  ///
  /// In zh, this message translates to:
  /// **'仅本地存储'**
  String get localOnlyStorage;

  /// No description provided for @localOnlyHelp.
  ///
  /// In zh, this message translates to:
  /// **'接入服务端后即可开启同步'**
  String get localOnlyHelp;

  /// No description provided for @confirmConnect.
  ///
  /// In zh, this message translates to:
  /// **'确认连接'**
  String get confirmConnect;

  /// No description provided for @apiSettingsSaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'API 设置保存失败，仍保持原存储模式。'**
  String get apiSettingsSaveFailed;

  /// No description provided for @confirmLogoutTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认退出登录？'**
  String get confirmLogoutTitle;

  /// No description provided for @confirmLogoutBody.
  ///
  /// In zh, this message translates to:
  /// **'本机账本数据会保留，下次登录后可继续使用。'**
  String get confirmLogoutBody;

  /// No description provided for @endpointUnsetLocal.
  ///
  /// In zh, this message translates to:
  /// **'未设置（仅本地存储）'**
  String get endpointUnsetLocal;

  /// No description provided for @login.
  ///
  /// In zh, this message translates to:
  /// **'登录'**
  String get login;

  /// No description provided for @register.
  ///
  /// In zh, this message translates to:
  /// **'注册'**
  String get register;

  /// No description provided for @email.
  ///
  /// In zh, this message translates to:
  /// **'邮箱'**
  String get email;

  /// No description provided for @emailTooLong.
  ///
  /// In zh, this message translates to:
  /// **'邮箱不能超过 254 个字符'**
  String get emailTooLong;

  /// No description provided for @invalidEmail.
  ///
  /// In zh, this message translates to:
  /// **'请输入有效邮箱'**
  String get invalidEmail;

  /// No description provided for @displayName.
  ///
  /// In zh, this message translates to:
  /// **'称呼'**
  String get displayName;

  /// No description provided for @enterDisplayName.
  ///
  /// In zh, this message translates to:
  /// **'请输入称呼'**
  String get enterDisplayName;

  /// No description provided for @displayNameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'称呼不能超过 80 个字符'**
  String get displayNameTooLong;

  /// No description provided for @password.
  ///
  /// In zh, this message translates to:
  /// **'密码'**
  String get password;

  /// No description provided for @showPassword.
  ///
  /// In zh, this message translates to:
  /// **'显示密码'**
  String get showPassword;

  /// No description provided for @hidePassword.
  ///
  /// In zh, this message translates to:
  /// **'隐藏密码'**
  String get hidePassword;

  /// No description provided for @passwordTooShort.
  ///
  /// In zh, this message translates to:
  /// **'密码至少 8 位'**
  String get passwordTooShort;

  /// No description provided for @passwordTooLong.
  ///
  /// In zh, this message translates to:
  /// **'密码不能超过 128 位'**
  String get passwordTooLong;

  /// No description provided for @registerAndContinue.
  ///
  /// In zh, this message translates to:
  /// **'注册并继续'**
  String get registerAndContinue;

  /// No description provided for @changeApiService.
  ///
  /// In zh, this message translates to:
  /// **'更换 API 服务'**
  String get changeApiService;

  /// No description provided for @apiAddressSaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'API 地址保存失败，请稍后重试。'**
  String get apiAddressSaveFailed;

  /// No description provided for @restoreSessionFailed.
  ///
  /// In zh, this message translates to:
  /// **'会话恢复失败。'**
  String get restoreSessionFailed;

  /// No description provided for @restoreSessionFailedRetry.
  ///
  /// In zh, this message translates to:
  /// **'恢复会话失败，请稍后重试。'**
  String get restoreSessionFailedRetry;

  /// No description provided for @loginFailedRetry.
  ///
  /// In zh, this message translates to:
  /// **'登录失败，请稍后重试。'**
  String get loginFailedRetry;

  /// No description provided for @registerFailedRetry.
  ///
  /// In zh, this message translates to:
  /// **'注册失败，请稍后重试。'**
  String get registerFailedRetry;

  /// No description provided for @logoutRemoteRevokeFailed.
  ///
  /// In zh, this message translates to:
  /// **'已清除本机登录状态，但服务器会话撤销失败。'**
  String get logoutRemoteRevokeFailed;

  /// No description provided for @sessionExpired.
  ///
  /// In zh, this message translates to:
  /// **'登录状态已失效，请重新登录。'**
  String get sessionExpired;

  /// No description provided for @invalidCredentials.
  ///
  /// In zh, this message translates to:
  /// **'邮箱或密码错误。'**
  String get invalidCredentials;

  /// No description provided for @emailTaken.
  ///
  /// In zh, this message translates to:
  /// **'该邮箱已注册。'**
  String get emailTaken;

  /// No description provided for @weakPassword.
  ///
  /// In zh, this message translates to:
  /// **'密码需为 8–128 位。'**
  String get weakPassword;

  /// No description provided for @cannotReachServer.
  ///
  /// In zh, this message translates to:
  /// **'无法连接服务器，请检查网络后重试。'**
  String get cannotReachServer;

  /// No description provided for @cannotReadSavedApi.
  ///
  /// In zh, this message translates to:
  /// **'无法读取已保存的 API 地址，请重新设置。'**
  String get cannotReadSavedApi;

  /// No description provided for @apiEndpointSetupTitle.
  ///
  /// In zh, this message translates to:
  /// **'API 服务配置'**
  String get apiEndpointSetupTitle;

  /// No description provided for @apiEndpointSetupSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'地址选填，留空时仅在本机存储'**
  String get apiEndpointSetupSubtitle;

  /// No description provided for @apiAddressOptional.
  ///
  /// In zh, this message translates to:
  /// **'API 地址（选填）'**
  String get apiAddressOptional;

  /// No description provided for @apiAddressHelper.
  ///
  /// In zh, this message translates to:
  /// **'原生端支持局域网 IP；留空则仅本地存储'**
  String get apiAddressHelper;

  /// No description provided for @saveSettings.
  ///
  /// In zh, this message translates to:
  /// **'保存设置'**
  String get saveSettings;

  /// No description provided for @requireHttpsLanOk.
  ///
  /// In zh, this message translates to:
  /// **'请使用 HTTPS；原生客户端也支持局域网 IP 地址'**
  String get requireHttpsLanOk;

  /// No description provided for @webReleaseHttps443.
  ///
  /// In zh, this message translates to:
  /// **'Web 正式版本仅支持 HTTPS 默认端口（443）'**
  String get webReleaseHttps443;

  /// No description provided for @apiOriginOnly.
  ///
  /// In zh, this message translates to:
  /// **'请输入不含路径、查询或凭据的 API 根地址'**
  String get apiOriginOnly;

  /// No description provided for @enterApiAddress.
  ///
  /// In zh, this message translates to:
  /// **'请输入 API 地址'**
  String get enterApiAddress;

  /// No description provided for @invalidHttpApiAddress.
  ///
  /// In zh, this message translates to:
  /// **'请输入有效的 HTTP(S) API 地址'**
  String get invalidHttpApiAddress;

  /// No description provided for @newCategory.
  ///
  /// In zh, this message translates to:
  /// **'新建分类'**
  String get newCategory;

  /// No description provided for @categoryTypeHeading.
  ///
  /// In zh, this message translates to:
  /// **'{type}分类'**
  String categoryTypeHeading(String type);

  /// No description provided for @categoryLevelCounts.
  ///
  /// In zh, this message translates to:
  /// **'{roots} 个一级 · {seconds} 个二级'**
  String categoryLevelCounts(int roots, int seconds);

  /// No description provided for @noCategoriesOfType.
  ///
  /// In zh, this message translates to:
  /// **'还没有{type}分类'**
  String noCategoriesOfType(String type);

  /// No description provided for @noCategoriesHint.
  ///
  /// In zh, this message translates to:
  /// **'新建一级分类后即可继续添加二级分类。'**
  String get noCategoriesHint;

  /// No description provided for @categoriesLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'分类加载失败'**
  String get categoriesLoadFailed;

  /// No description provided for @noSecondLevelCategories.
  ///
  /// In zh, this message translates to:
  /// **'暂无二级分类'**
  String get noSecondLevelCategories;

  /// No description provided for @secondLevelCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个二级分类'**
  String secondLevelCount(int count);

  /// No description provided for @addChildCategoryUnder.
  ///
  /// In zh, this message translates to:
  /// **'在{name}下新增二级分类'**
  String addChildCategoryUnder(String name);

  /// No description provided for @editNamedCategory.
  ///
  /// In zh, this message translates to:
  /// **'编辑{name}'**
  String editNamedCategory(String name);

  /// No description provided for @secondLevelCategory.
  ///
  /// In zh, this message translates to:
  /// **'二级分类'**
  String get secondLevelCategory;

  /// No description provided for @firstLevelCategory.
  ///
  /// In zh, this message translates to:
  /// **'一级分类'**
  String get firstLevelCategory;

  /// No description provided for @needParentCategoryFirst.
  ///
  /// In zh, this message translates to:
  /// **'请先新建一个同类型的一级分类'**
  String get needParentCategoryFirst;

  /// No description provided for @categorySaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'分类保存失败，请稍后重试'**
  String get categorySaveFailed;

  /// No description provided for @editCategory.
  ///
  /// In zh, this message translates to:
  /// **'编辑分类'**
  String get editCategory;

  /// No description provided for @categoryInfo.
  ///
  /// In zh, this message translates to:
  /// **'分类信息'**
  String get categoryInfo;

  /// No description provided for @categoryName.
  ///
  /// In zh, this message translates to:
  /// **'分类名称'**
  String get categoryName;

  /// No description provided for @flowType.
  ///
  /// In zh, this message translates to:
  /// **'收支类型'**
  String get flowType;

  /// No description provided for @categoryLevel.
  ///
  /// In zh, this message translates to:
  /// **'分类级别'**
  String get categoryLevel;

  /// No description provided for @parentCategory.
  ///
  /// In zh, this message translates to:
  /// **'上级分类'**
  String get parentCategory;

  /// No description provided for @categoryHasChildrenKeepRoot.
  ///
  /// In zh, this message translates to:
  /// **'该分类包含二级分类，级别保持为一级。'**
  String get categoryHasChildrenKeepRoot;

  /// No description provided for @categoryNotFound.
  ///
  /// In zh, this message translates to:
  /// **'分类不存在'**
  String get categoryNotFound;

  /// No description provided for @cannotNestRootWithChildren.
  ///
  /// In zh, this message translates to:
  /// **'包含二级分类的一级分类不能改为二级'**
  String get cannotNestRootWithChildren;

  /// No description provided for @enterCategoryName.
  ///
  /// In zh, this message translates to:
  /// **'请输入分类名称'**
  String get enterCategoryName;

  /// No description provided for @categoryNameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'分类名称不能超过 24 个字符'**
  String get categoryNameTooLong;

  /// No description provided for @invalidCategoryType.
  ///
  /// In zh, this message translates to:
  /// **'分类类型无效'**
  String get invalidCategoryType;

  /// No description provided for @categoryCannotBeOwnParent.
  ///
  /// In zh, this message translates to:
  /// **'分类不能作为自己的上级分类'**
  String get categoryCannotBeOwnParent;

  /// No description provided for @chooseSameTypeParent.
  ///
  /// In zh, this message translates to:
  /// **'请选择同类型的一级分类'**
  String get chooseSameTypeParent;

  /// No description provided for @categoryMaxTwoLevels.
  ///
  /// In zh, this message translates to:
  /// **'分类最多只能分为两级'**
  String get categoryMaxTwoLevels;

  /// No description provided for @duplicateCategoryName.
  ///
  /// In zh, this message translates to:
  /// **'同类型下已存在该分类'**
  String get duplicateCategoryName;

  /// No description provided for @editTransaction.
  ///
  /// In zh, this message translates to:
  /// **'编辑流水'**
  String get editTransaction;

  /// No description provided for @date.
  ///
  /// In zh, this message translates to:
  /// **'日期'**
  String get date;

  /// No description provided for @category.
  ///
  /// In zh, this message translates to:
  /// **'分类'**
  String get category;

  /// No description provided for @fromAccount.
  ///
  /// In zh, this message translates to:
  /// **'转出账户'**
  String get fromAccount;

  /// No description provided for @account.
  ///
  /// In zh, this message translates to:
  /// **'账户'**
  String get account;

  /// No description provided for @toAccount.
  ///
  /// In zh, this message translates to:
  /// **'转入账户'**
  String get toAccount;

  /// No description provided for @noteOptional.
  ///
  /// In zh, this message translates to:
  /// **'添加备注（可选）'**
  String get noteOptional;

  /// No description provided for @expenseAmountLabel.
  ///
  /// In zh, this message translates to:
  /// **'支出金额'**
  String get expenseAmountLabel;

  /// No description provided for @incomeAmountLabel.
  ///
  /// In zh, this message translates to:
  /// **'收入金额'**
  String get incomeAmountLabel;

  /// No description provided for @transferAmountLabel.
  ///
  /// In zh, this message translates to:
  /// **'转账金额'**
  String get transferAmountLabel;

  /// No description provided for @updateExpense.
  ///
  /// In zh, this message translates to:
  /// **'更新支出'**
  String get updateExpense;

  /// No description provided for @saveExpense.
  ///
  /// In zh, this message translates to:
  /// **'保存支出'**
  String get saveExpense;

  /// No description provided for @updateIncome.
  ///
  /// In zh, this message translates to:
  /// **'更新收入'**
  String get updateIncome;

  /// No description provided for @saveIncome.
  ///
  /// In zh, this message translates to:
  /// **'保存收入'**
  String get saveIncome;

  /// No description provided for @updateTransfer.
  ///
  /// In zh, this message translates to:
  /// **'更新转账'**
  String get updateTransfer;

  /// No description provided for @saveTransfer.
  ///
  /// In zh, this message translates to:
  /// **'保存转账'**
  String get saveTransfer;

  /// No description provided for @pickIncomeCategory.
  ///
  /// In zh, this message translates to:
  /// **'选择收入分类'**
  String get pickIncomeCategory;

  /// No description provided for @pickExpenseCategory.
  ///
  /// In zh, this message translates to:
  /// **'选择支出分类'**
  String get pickExpenseCategory;

  /// No description provided for @pickDate.
  ///
  /// In zh, this message translates to:
  /// **'选择日期'**
  String get pickDate;

  /// No description provided for @ok.
  ///
  /// In zh, this message translates to:
  /// **'确定'**
  String get ok;

  /// No description provided for @pickFromAccount.
  ///
  /// In zh, this message translates to:
  /// **'选择转出账户'**
  String get pickFromAccount;

  /// No description provided for @pickAccount.
  ///
  /// In zh, this message translates to:
  /// **'选择账户'**
  String get pickAccount;

  /// No description provided for @pickToAccount.
  ///
  /// In zh, this message translates to:
  /// **'选择转入账户'**
  String get pickToAccount;

  /// No description provided for @enterPositiveAmount.
  ///
  /// In zh, this message translates to:
  /// **'请输入大于 0 的金额'**
  String get enterPositiveAmount;

  /// No description provided for @missingCategoryOrAccount.
  ///
  /// In zh, this message translates to:
  /// **'当前账本缺少可用的分类或账户'**
  String get missingCategoryOrAccount;

  /// No description provided for @transferAccountsMustDiffer.
  ///
  /// In zh, this message translates to:
  /// **'转出账户和转入账户不能相同'**
  String get transferAccountsMustDiffer;

  /// No description provided for @finishEditing.
  ///
  /// In zh, this message translates to:
  /// **'完成编辑'**
  String get finishEditing;

  /// No description provided for @editCategoryAction.
  ///
  /// In zh, this message translates to:
  /// **'编辑分类'**
  String get editCategoryAction;

  /// No description provided for @noCategories.
  ///
  /// In zh, this message translates to:
  /// **'暂无分类'**
  String get noCategories;

  /// No description provided for @noAccounts.
  ///
  /// In zh, this message translates to:
  /// **'暂无可用账户'**
  String get noAccounts;

  /// No description provided for @addCategory.
  ///
  /// In zh, this message translates to:
  /// **'新增分类'**
  String get addCategory;

  /// No description provided for @parentSecondLevel.
  ///
  /// In zh, this message translates to:
  /// **'{parent} · 二级分类'**
  String parentSecondLevel(String parent);

  /// No description provided for @editNamed.
  ///
  /// In zh, this message translates to:
  /// **'编辑{name}'**
  String editNamed(String name);

  /// No description provided for @selectNamed.
  ///
  /// In zh, this message translates to:
  /// **'选择{name}'**
  String selectNamed(String name);

  /// No description provided for @backspace.
  ///
  /// In zh, this message translates to:
  /// **'退格'**
  String get backspace;

  /// No description provided for @decimalPoint.
  ///
  /// In zh, this message translates to:
  /// **'小数点'**
  String get decimalPoint;

  /// No description provided for @notSignedInBudgets.
  ///
  /// In zh, this message translates to:
  /// **'尚未登录同步，无法加载预算目标'**
  String get notSignedInBudgets;

  /// No description provided for @createExpenseCategoryFirst.
  ///
  /// In zh, this message translates to:
  /// **'请先创建一个支出分类，再设置预算目标'**
  String get createExpenseCategoryFirst;

  /// No description provided for @notSignedInCreateBudget.
  ///
  /// In zh, this message translates to:
  /// **'尚未登录同步，无法创建预算目标'**
  String get notSignedInCreateBudget;

  /// No description provided for @allExpenses.
  ///
  /// In zh, this message translates to:
  /// **'全部支出'**
  String get allExpenses;

  /// No description provided for @expenseCategory.
  ///
  /// In zh, this message translates to:
  /// **'支出分类'**
  String get expenseCategory;

  /// No description provided for @cannotReachService.
  ///
  /// In zh, this message translates to:
  /// **'无法连接服务，请检查网络后重试'**
  String get cannotReachService;

  /// No description provided for @budgetsLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'预算目标加载失败，请稍后重试'**
  String get budgetsLoadFailed;

  /// No description provided for @refreshBudgets.
  ///
  /// In zh, this message translates to:
  /// **'刷新预算目标'**
  String get refreshBudgets;

  /// No description provided for @addBudget.
  ///
  /// In zh, this message translates to:
  /// **'新增预算目标'**
  String get addBudget;

  /// No description provided for @noBudgets.
  ///
  /// In zh, this message translates to:
  /// **'还没有预算目标'**
  String get noBudgets;

  /// No description provided for @noBudgetsHint.
  ///
  /// In zh, this message translates to:
  /// **'为支出分类设定每月上限，随时掌握进度。'**
  String get noBudgetsHint;

  /// No description provided for @setFirstBudget.
  ///
  /// In zh, this message translates to:
  /// **'设置第一个目标'**
  String get setFirstBudget;

  /// No description provided for @thisMonthTargets.
  ///
  /// In zh, this message translates to:
  /// **'本月目标'**
  String get thisMonthTargets;

  /// No description provided for @itemCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 项'**
  String itemCount(int count);

  /// No description provided for @budgetDefaultName.
  ///
  /// In zh, this message translates to:
  /// **'本月{name}'**
  String budgetDefaultName(String name);

  /// No description provided for @enterPositiveDecimalAmount.
  ///
  /// In zh, this message translates to:
  /// **'请输入大于 0 且最多两位小数的金额'**
  String get enterPositiveDecimalAmount;

  /// No description provided for @setBudgetTarget.
  ///
  /// In zh, this message translates to:
  /// **'设置预算目标'**
  String get setBudgetTarget;

  /// No description provided for @thisMonth.
  ///
  /// In zh, this message translates to:
  /// **'本月'**
  String get thisMonth;

  /// No description provided for @targetName.
  ///
  /// In zh, this message translates to:
  /// **'目标名称'**
  String get targetName;

  /// No description provided for @monthlyAmount.
  ///
  /// In zh, this message translates to:
  /// **'每月金额'**
  String get monthlyAmount;

  /// No description provided for @saveTarget.
  ///
  /// In zh, this message translates to:
  /// **'保存目标'**
  String get saveTarget;

  /// No description provided for @monthTotalTarget.
  ///
  /// In zh, this message translates to:
  /// **'本月总目标'**
  String get monthTotalTarget;

  /// No description provided for @overBudget.
  ///
  /// In zh, this message translates to:
  /// **'已超出'**
  String get overBudget;

  /// No description provided for @budgetTarget.
  ///
  /// In zh, this message translates to:
  /// **'预算目标'**
  String get budgetTarget;

  /// No description provided for @monthlyWithCategory.
  ///
  /// In zh, this message translates to:
  /// **'每月 · {category}'**
  String monthlyWithCategory(String category);

  /// No description provided for @spentAmount.
  ///
  /// In zh, this message translates to:
  /// **'已用 {amount}'**
  String spentAmount(String amount);

  /// No description provided for @overByAmount.
  ///
  /// In zh, this message translates to:
  /// **'超出 {amount}'**
  String overByAmount(String amount);

  /// No description provided for @remainingAmount.
  ///
  /// In zh, this message translates to:
  /// **'剩余 {amount}'**
  String remainingAmount(String amount);

  /// No description provided for @notSignedInSync.
  ///
  /// In zh, this message translates to:
  /// **'尚未登录同步'**
  String get notSignedInSync;

  /// No description provided for @attachmentsUpload.
  ///
  /// In zh, this message translates to:
  /// **'附件上传'**
  String get attachmentsUpload;

  /// No description provided for @attachmentsHelp.
  ///
  /// In zh, this message translates to:
  /// **'HMAC 签名直传本地对象存储：创建会话 → PUT → complete。'**
  String get attachmentsHelp;

  /// No description provided for @uploading.
  ///
  /// In zh, this message translates to:
  /// **'上传中…'**
  String get uploading;

  /// No description provided for @uploadDemoFile.
  ///
  /// In zh, this message translates to:
  /// **'上传演示文件'**
  String get uploadDemoFile;

  /// No description provided for @noConflicts.
  ///
  /// In zh, this message translates to:
  /// **'当前无冲突'**
  String get noConflicts;

  /// No description provided for @conflictSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'{reason} · 远端版本 {version}'**
  String conflictSubtitle(String reason, String version);

  /// No description provided for @useRemote.
  ///
  /// In zh, this message translates to:
  /// **'采用远端'**
  String get useRemote;

  /// No description provided for @keepLocal.
  ///
  /// In zh, this message translates to:
  /// **'保留本地'**
  String get keepLocal;

  /// No description provided for @copiedToClipboard.
  ///
  /// In zh, this message translates to:
  /// **'已复制到剪贴板'**
  String get copiedToClipboard;

  /// No description provided for @copyCsv.
  ///
  /// In zh, this message translates to:
  /// **'复制 CSV'**
  String get copyCsv;

  /// No description provided for @notSignedInInvites.
  ///
  /// In zh, this message translates to:
  /// **'尚未登录同步，无法加载邀请'**
  String get notSignedInInvites;

  /// No description provided for @familySharing.
  ///
  /// In zh, this message translates to:
  /// **'家庭共享'**
  String get familySharing;

  /// No description provided for @inviteEmail.
  ///
  /// In zh, this message translates to:
  /// **'邀请邮箱'**
  String get inviteEmail;

  /// No description provided for @sendInvite.
  ///
  /// In zh, this message translates to:
  /// **'发送邀请'**
  String get sendInvite;

  /// No description provided for @sentInvites.
  ///
  /// In zh, this message translates to:
  /// **'已发出邀请'**
  String get sentInvites;

  /// No description provided for @inviteRoleToken.
  ///
  /// In zh, this message translates to:
  /// **'角色 {role} · token {token}'**
  String inviteRoleToken(String role, String token);

  /// No description provided for @fxRates.
  ///
  /// In zh, this message translates to:
  /// **'汇率'**
  String get fxRates;

  /// No description provided for @quoteCurrencyVsCny.
  ///
  /// In zh, this message translates to:
  /// **'报价币（相对 CNY）'**
  String get quoteCurrencyVsCny;

  /// No description provided for @exchangeRate.
  ///
  /// In zh, this message translates to:
  /// **'汇率'**
  String get exchangeRate;

  /// No description provided for @monthlyRent.
  ///
  /// In zh, this message translates to:
  /// **'每月房租'**
  String get monthlyRent;

  /// No description provided for @createdWillPostSoon.
  ///
  /// In zh, this message translates to:
  /// **'已创建，Worker 约 1 分钟内入账'**
  String get createdWillPostSoon;

  /// No description provided for @createdWillPostTomorrow.
  ///
  /// In zh, this message translates to:
  /// **'已创建，明日起由 Worker 入账'**
  String get createdWillPostTomorrow;

  /// No description provided for @recurring.
  ///
  /// In zh, this message translates to:
  /// **'周期记账'**
  String get recurring;

  /// No description provided for @ruleName.
  ///
  /// In zh, this message translates to:
  /// **'规则名称'**
  String get ruleName;

  /// No description provided for @amountInvalid.
  ///
  /// In zh, this message translates to:
  /// **'请输入有效的金额'**
  String get amountInvalid;

  /// No description provided for @amountRequired.
  ///
  /// In zh, this message translates to:
  /// **'请填写金额'**
  String get amountRequired;

  /// No description provided for @amountMustBePositive.
  ///
  /// In zh, this message translates to:
  /// **'金额必须大于零'**
  String get amountMustBePositive;

  /// No description provided for @merchantOptional.
  ///
  /// In zh, this message translates to:
  /// **'商户（可选）'**
  String get merchantOptional;

  /// No description provided for @note.
  ///
  /// In zh, this message translates to:
  /// **'备注'**
  String get note;

  /// No description provided for @runNow.
  ///
  /// In zh, this message translates to:
  /// **'立即调度（runNow）'**
  String get runNow;

  /// No description provided for @createRule.
  ///
  /// In zh, this message translates to:
  /// **'创建规则'**
  String get createRule;

  /// No description provided for @upgraded.
  ///
  /// In zh, this message translates to:
  /// **'已升级'**
  String get upgraded;

  /// No description provided for @subscription.
  ///
  /// In zh, this message translates to:
  /// **'订阅权益'**
  String get subscription;

  /// No description provided for @currentPlan.
  ///
  /// In zh, this message translates to:
  /// **'当前方案'**
  String get currentPlan;

  /// No description provided for @devUpgradePlus.
  ///
  /// In zh, this message translates to:
  /// **'开发升级 Plus（附件/高级报表）'**
  String get devUpgradePlus;

  /// No description provided for @devUpgradeFamily.
  ///
  /// In zh, this message translates to:
  /// **'开发升级 Family（邀请）'**
  String get devUpgradeFamily;

  /// No description provided for @downgradeFree.
  ///
  /// In zh, this message translates to:
  /// **'降回 Free'**
  String get downgradeFree;

  /// No description provided for @statusLabel.
  ///
  /// In zh, this message translates to:
  /// **'状态：{label}'**
  String statusLabel(String label);

  /// No description provided for @cursorLabel.
  ///
  /// In zh, this message translates to:
  /// **'游标：{cursor}'**
  String cursorLabel(int cursor);

  /// No description provided for @pendingLabel.
  ///
  /// In zh, this message translates to:
  /// **'待推送：{count}'**
  String pendingLabel(int count);

  /// No description provided for @remoteBookLabel.
  ///
  /// In zh, this message translates to:
  /// **'远端账本：{id}'**
  String remoteBookLabel(String id);

  /// No description provided for @errorLabel.
  ///
  /// In zh, this message translates to:
  /// **'错误：{error}'**
  String errorLabel(String error);

  /// No description provided for @syncSuccess.
  ///
  /// In zh, this message translates to:
  /// **'同步成功 cursor={cursor}'**
  String syncSuccess(int cursor);

  /// No description provided for @syncFailed.
  ///
  /// In zh, this message translates to:
  /// **'同步失败：{message}'**
  String syncFailed(String message);

  /// No description provided for @syncNow.
  ///
  /// In zh, this message translates to:
  /// **'立即同步'**
  String get syncNow;

  /// No description provided for @noRemoteBook.
  ///
  /// In zh, this message translates to:
  /// **'无远端账本'**
  String get noRemoteBook;

  /// No description provided for @revisionHistory.
  ///
  /// In zh, this message translates to:
  /// **'历史版本'**
  String get revisionHistory;

  /// No description provided for @syncReady.
  ///
  /// In zh, this message translates to:
  /// **'就绪'**
  String get syncReady;

  /// No description provided for @syncError.
  ///
  /// In zh, this message translates to:
  /// **'出错'**
  String get syncError;

  /// No description provided for @bookBoundToOtherAccount.
  ///
  /// In zh, this message translates to:
  /// **'本地账本已绑定到其他账户，已停止同步。'**
  String get bookBoundToOtherAccount;

  /// No description provided for @searchTransactionsHint.
  ///
  /// In zh, this message translates to:
  /// **'搜索备注、分类、账户或金额'**
  String get searchTransactionsHint;

  /// No description provided for @noSearchResults.
  ///
  /// In zh, this message translates to:
  /// **'没有匹配的流水'**
  String get noSearchResults;

  /// No description provided for @noSearchResultsMessage.
  ///
  /// In zh, this message translates to:
  /// **'试试其他关键字，或清空搜索'**
  String get noSearchResultsMessage;

  /// No description provided for @feedSourceFilterAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get feedSourceFilterAll;

  /// No description provided for @feedSourceFilterAuto.
  ///
  /// In zh, this message translates to:
  /// **'自动'**
  String get feedSourceFilterAuto;

  /// No description provided for @feedSourceFilterManual.
  ///
  /// In zh, this message translates to:
  /// **'手动'**
  String get feedSourceFilterManual;

  /// No description provided for @feedSourceFilterAutoTooltip.
  ///
  /// In zh, this message translates to:
  /// **'只显示由微信 / 支付宝通知自动入账的交易'**
  String get feedSourceFilterAutoTooltip;

  /// No description provided for @feedSourceBadgeTooltip.
  ///
  /// In zh, this message translates to:
  /// **'来自支付通知自动入账'**
  String get feedSourceBadgeTooltip;

  /// No description provided for @feedMonthlySummaryAll.
  ///
  /// In zh, this message translates to:
  /// **'本月总览'**
  String get feedMonthlySummaryAll;

  /// No description provided for @feedMonthlySummaryAuto.
  ///
  /// In zh, this message translates to:
  /// **'本月自动入账'**
  String get feedMonthlySummaryAuto;

  /// No description provided for @feedMonthlySummaryManual.
  ///
  /// In zh, this message translates to:
  /// **'本月手动入账'**
  String get feedMonthlySummaryManual;

  /// No description provided for @securitySection.
  ///
  /// In zh, this message translates to:
  /// **'安全'**
  String get securitySection;

  /// No description provided for @appLock.
  ///
  /// In zh, this message translates to:
  /// **'应用锁'**
  String get appLock;

  /// No description provided for @appLockSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'用 PIN 或生物识别保护打开应用'**
  String get appLockSubtitle;

  /// No description provided for @appLockBody.
  ///
  /// In zh, this message translates to:
  /// **'启用后，冷启动和回到前台需要解锁。PIN 始终可用；可再打开指纹或面容。'**
  String get appLockBody;

  /// No description provided for @enableAppLock.
  ///
  /// In zh, this message translates to:
  /// **'启用应用锁'**
  String get enableAppLock;

  /// No description provided for @disableAppLock.
  ///
  /// In zh, this message translates to:
  /// **'关闭应用锁'**
  String get disableAppLock;

  /// No description provided for @appLockPin.
  ///
  /// In zh, this message translates to:
  /// **'PIN'**
  String get appLockPin;

  /// No description provided for @appLockPinConfirm.
  ///
  /// In zh, this message translates to:
  /// **'确认 PIN'**
  String get appLockPinConfirm;

  /// No description provided for @appLockPinHint.
  ///
  /// In zh, this message translates to:
  /// **'4 到 8 位数字'**
  String get appLockPinHint;

  /// No description provided for @unlock.
  ///
  /// In zh, this message translates to:
  /// **'解锁'**
  String get unlock;

  /// No description provided for @wrongPin.
  ///
  /// In zh, this message translates to:
  /// **'PIN 不正确'**
  String get wrongPin;

  /// No description provided for @pinMismatch.
  ///
  /// In zh, this message translates to:
  /// **'两次 PIN 不一致'**
  String get pinMismatch;

  /// No description provided for @invalidPin.
  ///
  /// In zh, this message translates to:
  /// **'请输入 4 到 8 位数字'**
  String get invalidPin;

  /// No description provided for @appLockedTitle.
  ///
  /// In zh, this message translates to:
  /// **'已锁定'**
  String get appLockedTitle;

  /// No description provided for @unlockWithBiometrics.
  ///
  /// In zh, this message translates to:
  /// **'用指纹或面容解锁'**
  String get unlockWithBiometrics;

  /// No description provided for @useBiometrics.
  ///
  /// In zh, this message translates to:
  /// **'生物识别解锁'**
  String get useBiometrics;

  /// No description provided for @useBiometricsSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'打开应用时优先用指纹或面容，失败再输入 PIN'**
  String get useBiometricsSubtitle;

  /// No description provided for @biometricsUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'这台设备没有可用的生物识别'**
  String get biometricsUnavailable;

  /// No description provided for @importSelectAll.
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get importSelectAll;

  /// No description provided for @importSelectNone.
  ///
  /// In zh, this message translates to:
  /// **'全不选'**
  String get importSelectNone;

  /// No description provided for @importDuplicateHint.
  ///
  /// In zh, this message translates to:
  /// **'账本里已有同日同额同备注，已取消勾选'**
  String get importDuplicateHint;

  /// No description provided for @importHelp.
  ///
  /// In zh, this message translates to:
  /// **'支持支付宝、微信导出的 CSV（UTF-8 或 GBK）。退款和关闭单会跳过。确认后才会写入账本。'**
  String get importHelp;

  /// No description provided for @importCsv.
  ///
  /// In zh, this message translates to:
  /// **'导入账单'**
  String get importCsv;

  /// No description provided for @importCsvSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'从支付宝、微信或导出的 CSV 导入'**
  String get importCsvSubtitle;

  /// No description provided for @importCsvTitle.
  ///
  /// In zh, this message translates to:
  /// **'导入账单'**
  String get importCsvTitle;

  /// No description provided for @pickCsv.
  ///
  /// In zh, this message translates to:
  /// **'选择 CSV 文件'**
  String get pickCsv;

  /// No description provided for @importConfirm.
  ///
  /// In zh, this message translates to:
  /// **'确认入账'**
  String get importConfirm;

  /// No description provided for @importSelectedCount.
  ///
  /// In zh, this message translates to:
  /// **'将导入 {count} 笔'**
  String importSelectedCount(int count);

  /// No description provided for @importedCount.
  ///
  /// In zh, this message translates to:
  /// **'已导入 {count} 笔'**
  String importedCount(int count);

  /// No description provided for @importNothing.
  ///
  /// In zh, this message translates to:
  /// **'没有可导入的记录'**
  String get importNothing;

  /// No description provided for @saveCsvFile.
  ///
  /// In zh, this message translates to:
  /// **'保存 / 分享'**
  String get saveCsvFile;

  /// No description provided for @csvSaved.
  ///
  /// In zh, this message translates to:
  /// **'已导出文件'**
  String get csvSaved;

  /// No description provided for @allExpensesBudgetName.
  ///
  /// In zh, this message translates to:
  /// **'全部支出预算'**
  String get allExpensesBudgetName;

  /// No description provided for @dayOfMonth.
  ///
  /// In zh, this message translates to:
  /// **'每月几号'**
  String get dayOfMonth;

  /// No description provided for @nextRunDate.
  ///
  /// In zh, this message translates to:
  /// **'下次入账 {date}'**
  String nextRunDate(String date);

  /// No description provided for @recurringLocalHelp.
  ///
  /// In zh, this message translates to:
  /// **'每月 1 到 31 日自动记账；没有那天就记在月末。只保存在本机，重复的不会再记一笔。'**
  String get recurringLocalHelp;

  /// No description provided for @recurringSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'每月固定日期自动记账'**
  String get recurringSubtitle;

  /// No description provided for @attachmentsLocalHelp.
  ///
  /// In zh, this message translates to:
  /// **'附件始终先保存在本机；登录后可额外上传到云端存储。'**
  String get attachmentsLocalHelp;

  /// No description provided for @attachmentsSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'本地优先，可选云端上传'**
  String get attachmentsSubtitle;

  /// No description provided for @attachmentCloudUpload.
  ///
  /// In zh, this message translates to:
  /// **'上传到云端'**
  String get attachmentCloudUpload;

  /// No description provided for @attachmentCloudRetry.
  ///
  /// In zh, this message translates to:
  /// **'重试云端上传'**
  String get attachmentCloudRetry;

  /// No description provided for @attachmentCloudUploaded.
  ///
  /// In zh, this message translates to:
  /// **'已上传云端'**
  String get attachmentCloudUploaded;

  /// No description provided for @attachmentCloudUploading.
  ///
  /// In zh, this message translates to:
  /// **'正在上传云端'**
  String get attachmentCloudUploading;

  /// No description provided for @attachmentCloudFailed.
  ///
  /// In zh, this message translates to:
  /// **'云端上传失败'**
  String get attachmentCloudFailed;

  /// No description provided for @attachmentCloudSignIn.
  ///
  /// In zh, this message translates to:
  /// **'登录后可上传附件'**
  String get attachmentCloudSignIn;

  /// No description provided for @attachmentCloudUploadSuccess.
  ///
  /// In zh, this message translates to:
  /// **'附件已上传'**
  String get attachmentCloudUploadSuccess;

  /// No description provided for @attachmentCloudUploadFailure.
  ///
  /// In zh, this message translates to:
  /// **'附件上传失败，请稍后重试。'**
  String get attachmentCloudUploadFailure;

  /// No description provided for @attachmentCloudDeleteFailure.
  ///
  /// In zh, this message translates to:
  /// **'无法删除云端附件，请稍后重试。'**
  String get attachmentCloudDeleteFailure;

  /// No description provided for @attachmentCloudSyncFailure.
  ///
  /// In zh, this message translates to:
  /// **'云端附件刷新失败。'**
  String get attachmentCloudSyncFailure;

  /// No description provided for @addAttachment.
  ///
  /// In zh, this message translates to:
  /// **'添加文件'**
  String get addAttachment;

  /// No description provided for @addImage.
  ///
  /// In zh, this message translates to:
  /// **'添加图片'**
  String get addImage;

  /// No description provided for @noAttachments.
  ///
  /// In zh, this message translates to:
  /// **'还没有附件'**
  String get noAttachments;

  /// No description provided for @monthBudgetProgress.
  ///
  /// In zh, this message translates to:
  /// **'本月预算'**
  String get monthBudgetProgress;

  /// No description provided for @lastDayOfMonthHint.
  ///
  /// In zh, this message translates to:
  /// **'该月没有这天则记在月末'**
  String get lastDayOfMonthHint;

  /// No description provided for @deleteBudget.
  ///
  /// In zh, this message translates to:
  /// **'删除预算'**
  String get deleteBudget;

  /// No description provided for @pauseRule.
  ///
  /// In zh, this message translates to:
  /// **'暂停'**
  String get pauseRule;

  /// No description provided for @resumeRule.
  ///
  /// In zh, this message translates to:
  /// **'启用'**
  String get resumeRule;

  /// No description provided for @deleteRule.
  ///
  /// In zh, this message translates to:
  /// **'删除规则'**
  String get deleteRule;

  /// No description provided for @kindLabel.
  ///
  /// In zh, this message translates to:
  /// **'类型'**
  String get kindLabel;

  /// No description provided for @kindExpense.
  ///
  /// In zh, this message translates to:
  /// **'支出'**
  String get kindExpense;

  /// No description provided for @kindIncome.
  ///
  /// In zh, this message translates to:
  /// **'收入'**
  String get kindIncome;

  /// No description provided for @fundingAccount.
  ///
  /// In zh, this message translates to:
  /// **'资金账户'**
  String get fundingAccount;

  /// No description provided for @autoLedgerSection.
  ///
  /// In zh, this message translates to:
  /// **'自动记账'**
  String get autoLedgerSection;

  /// No description provided for @autoLedgerTitle.
  ///
  /// In zh, this message translates to:
  /// **'自动捕捉支付通知'**
  String get autoLedgerTitle;

  /// No description provided for @autoLedgerSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'读取微信和支付宝通知，自动入账为支出或收入'**
  String get autoLedgerSubtitle;

  /// No description provided for @autoLedgerEnable.
  ///
  /// In zh, this message translates to:
  /// **'开启自动记账'**
  String get autoLedgerEnable;

  /// No description provided for @autoLedgerDisable.
  ///
  /// In zh, this message translates to:
  /// **'关闭自动记账'**
  String get autoLedgerDisable;

  /// No description provided for @autoLedgerGranted.
  ///
  /// In zh, this message translates to:
  /// **'已授予通知使用权'**
  String get autoLedgerGranted;

  /// No description provided for @autoLedgerNotGranted.
  ///
  /// In zh, this message translates to:
  /// **'尚未授予通知使用权'**
  String get autoLedgerNotGranted;

  /// No description provided for @autoLedgerOpenSettings.
  ///
  /// In zh, this message translates to:
  /// **'打开通知设置'**
  String get autoLedgerOpenSettings;

  /// No description provided for @autoLedgerSyncNow.
  ///
  /// In zh, this message translates to:
  /// **'立即同步待入账通知'**
  String get autoLedgerSyncNow;

  /// No description provided for @autoLedgerSyncSummary.
  ///
  /// In zh, this message translates to:
  /// **'已入账 {posted}，重复 {duplicates}，已跳过 {skipped}'**
  String autoLedgerSyncSummary(int posted, int duplicates, int skipped);

  /// No description provided for @autoLedgerEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无待入账通知'**
  String get autoLedgerEmpty;

  /// No description provided for @autoLedgerFailed.
  ///
  /// In zh, this message translates to:
  /// **'无法读取通知权限状态'**
  String get autoLedgerFailed;

  /// No description provided for @amountYuan.
  ///
  /// In zh, this message translates to:
  /// **'金额（元）'**
  String get amountYuan;

  /// No description provided for @autoLedgerPendingCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 条待入账'**
  String autoLedgerPendingCount(int count);

  /// No description provided for @autoLedgerPlatformWechat.
  ///
  /// In zh, this message translates to:
  /// **'微信支付'**
  String get autoLedgerPlatformWechat;

  /// No description provided for @autoLedgerPlatformAlipay.
  ///
  /// In zh, this message translates to:
  /// **'支付宝'**
  String get autoLedgerPlatformAlipay;

  /// No description provided for @autoLedgerPlatformUnknown.
  ///
  /// In zh, this message translates to:
  /// **'未知平台'**
  String get autoLedgerPlatformUnknown;

  /// No description provided for @autoLedgerRescueTitle.
  ///
  /// In zh, this message translates to:
  /// **'手动入账这条通知'**
  String get autoLedgerRescueTitle;

  /// No description provided for @autoLedgerRescueReason.
  ///
  /// In zh, this message translates to:
  /// **'失败原因：{reason}'**
  String autoLedgerRescueReason(String reason);

  /// No description provided for @autoLedgerRescuePlatform.
  ///
  /// In zh, this message translates to:
  /// **'平台'**
  String get autoLedgerRescuePlatform;

  /// No description provided for @autoLedgerRescueTime.
  ///
  /// In zh, this message translates to:
  /// **'时间'**
  String get autoLedgerRescueTime;

  /// No description provided for @autoLedgerRescueRawLabel.
  ///
  /// In zh, this message translates to:
  /// **'通知原文'**
  String get autoLedgerRescueRawLabel;

  /// No description provided for @autoLedgerRescueSubmit.
  ///
  /// In zh, this message translates to:
  /// **'保存到账本'**
  String get autoLedgerRescueSubmit;

  /// No description provided for @autoLedgerRescueAlreadySaved.
  ///
  /// In zh, this message translates to:
  /// **'这条已经入过账了。'**
  String get autoLedgerRescueAlreadySaved;

  /// No description provided for @autoLedgerRescueCategoryLabel.
  ///
  /// In zh, this message translates to:
  /// **'分类'**
  String get autoLedgerRescueCategoryLabel;

  /// No description provided for @autoLedgerRescueLearnRule.
  ///
  /// In zh, this message translates to:
  /// **'记住这条商户 → 分类规则'**
  String get autoLedgerRescueLearnRule;

  /// No description provided for @autoLedgerRescueLearnRuleHint.
  ///
  /// In zh, this message translates to:
  /// **'以后同一家商户的通知会自动入到这里。'**
  String get autoLedgerRescueLearnRuleHint;

  /// No description provided for @autoLedgerRescueLearnRuleToast.
  ///
  /// In zh, this message translates to:
  /// **'已记住规则，下次这家商户会自动入账。'**
  String get autoLedgerRescueLearnRuleToast;

  /// No description provided for @all.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get all;

  /// No description provided for @autoLedgerUnparsedEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无未识别的通知'**
  String get autoLedgerUnparsedEmpty;

  /// No description provided for @autoLedgerUnparsedEmptyHint.
  ///
  /// In zh, this message translates to:
  /// **'无法识别为入账或出账的通知会出现在这里。'**
  String get autoLedgerUnparsedEmptyHint;

  /// No description provided for @autoLedgerUnparsedCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 条未识别'**
  String autoLedgerUnparsedCount(int count);

  /// No description provided for @autoLedgerUnparsedDismiss.
  ///
  /// In zh, this message translates to:
  /// **'全部忽略'**
  String get autoLedgerUnparsedDismiss;

  /// No description provided for @autoLedgerUnparsedCopy.
  ///
  /// In zh, this message translates to:
  /// **'复制原文'**
  String get autoLedgerUnparsedCopy;

  /// No description provided for @autoLedgerUnparsedCopied.
  ///
  /// In zh, this message translates to:
  /// **'已复制原文'**
  String get autoLedgerUnparsedCopied;

  /// No description provided for @autoLedgerBulkRescueTitle.
  ///
  /// In zh, this message translates to:
  /// **'批量入账（{count} 条）'**
  String autoLedgerBulkRescueTitle(int count);

  /// No description provided for @autoLedgerBulkRescueSummary.
  ///
  /// In zh, this message translates to:
  /// **'将使用同一个金额和分类入账 {count} 条记录。'**
  String autoLedgerBulkRescueSummary(int count);

  /// No description provided for @autoLedgerBulkRescueAmountHint.
  ///
  /// In zh, this message translates to:
  /// **'这笔批量里 {count} 条都用同一个金额。'**
  String autoLedgerBulkRescueAmountHint(int count);

  /// No description provided for @autoLedgerBulkRescueConfirm.
  ///
  /// In zh, this message translates to:
  /// **'入账 {count} 条'**
  String autoLedgerBulkRescueConfirm(int count);

  /// No description provided for @autoLedgerBulkSelectedCount.
  ///
  /// In zh, this message translates to:
  /// **'已选 {count} 条'**
  String autoLedgerBulkSelectedCount(int count);

  /// No description provided for @autoLedgerBulkClear.
  ///
  /// In zh, this message translates to:
  /// **'清空'**
  String get autoLedgerBulkClear;

  /// No description provided for @autoLedgerBulkRescue.
  ///
  /// In zh, this message translates to:
  /// **'入账 ({count})'**
  String autoLedgerBulkRescue(int count);

  /// No description provided for @autoLedgerBulkRescueSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已成功入账 {count} 条。'**
  String autoLedgerBulkRescueSuccess(int count);

  /// No description provided for @autoLedgerBulkRescuePartial.
  ///
  /// In zh, this message translates to:
  /// **'成功 {rescued} 条，失败 {failed} 条。'**
  String autoLedgerBulkRescuePartial(int rescued, int failed);

  /// No description provided for @autoLedgerBulkRescueTotalPreview.
  ///
  /// In zh, this message translates to:
  /// **'{count} 笔 × ¥{unit} = ¥{total}'**
  String autoLedgerBulkRescueTotalPreview(int count, String unit, String total);

  /// No description provided for @autoLedgerBacklogTitle.
  ///
  /// In zh, this message translates to:
  /// **'{count} 条通知待处理'**
  String autoLedgerBacklogTitle(int count);

  /// No description provided for @autoLedgerBacklogDominantHint.
  ///
  /// In zh, this message translates to:
  /// **'其中最多的是 {reason}（{count} 条），可以添加商户规则覆盖这种情况。'**
  String autoLedgerBacklogDominantHint(String reason, int count);

  /// No description provided for @autoLedgerBacklogAction.
  ///
  /// In zh, this message translates to:
  /// **'去看看'**
  String get autoLedgerBacklogAction;

  /// No description provided for @selectAll.
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get selectAll;

  /// No description provided for @autoLedgerRulesTitle.
  ///
  /// In zh, this message translates to:
  /// **'商户分类规则'**
  String get autoLedgerRulesTitle;

  /// No description provided for @autoLedgerRulesSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'告诉 Ledgerly 某个商户应归入哪个分类。自定义规则优先于内置默认。'**
  String get autoLedgerRulesSubtitle;

  /// No description provided for @autoLedgerRulesEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚未添加自定义规则'**
  String get autoLedgerRulesEmpty;

  /// No description provided for @autoLedgerRulesEmptyHint.
  ///
  /// In zh, this message translates to:
  /// **'只要某条通知被误分类，可以手动添加一条规则。规则仅保存在本机。'**
  String get autoLedgerRulesEmptyHint;

  /// No description provided for @autoLedgerRuleAddTitle.
  ///
  /// In zh, this message translates to:
  /// **'新增分类规则'**
  String get autoLedgerRuleAddTitle;

  /// No description provided for @autoLedgerRuleEditTitle.
  ///
  /// In zh, this message translates to:
  /// **'编辑分类规则'**
  String get autoLedgerRuleEditTitle;

  /// No description provided for @autoLedgerRuleAdd.
  ///
  /// In zh, this message translates to:
  /// **'添加规则'**
  String get autoLedgerRuleAdd;

  /// No description provided for @autoLedgerRuleNeedlesLabel.
  ///
  /// In zh, this message translates to:
  /// **'匹配关键词'**
  String get autoLedgerRuleNeedlesLabel;

  /// No description provided for @autoLedgerRuleNeedlesHelper.
  ///
  /// In zh, this message translates to:
  /// **'多个关键词请用逗号分隔。任一匹配即生效。'**
  String get autoLedgerRuleNeedlesHelper;

  /// No description provided for @autoLedgerRuleCategoryLabel.
  ///
  /// In zh, this message translates to:
  /// **'默认分类'**
  String get autoLedgerRuleCategoryLabel;

  /// No description provided for @autoLedgerRuleChooseCategory.
  ///
  /// In zh, this message translates to:
  /// **'请先选择一个分类。'**
  String get autoLedgerRuleChooseCategory;

  /// No description provided for @autoLedgerRuleNeedNeedle.
  ///
  /// In zh, this message translates to:
  /// **'至少添加一个匹配关键词。'**
  String get autoLedgerRuleNeedNeedle;

  /// No description provided for @autoLedgerRuleDeleteTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除该规则？'**
  String get autoLedgerRuleDeleteTitle;

  /// No description provided for @autoLedgerRuleDeleteBody.
  ///
  /// In zh, this message translates to:
  /// **'以后匹配该规则的通知将回落到内置默认。'**
  String get autoLedgerRuleDeleteBody;

  /// No description provided for @systemSection.
  ///
  /// In zh, this message translates to:
  /// **'系统'**
  String get systemSection;

  /// No description provided for @keyboardShortcutsTitle.
  ///
  /// In zh, this message translates to:
  /// **'键盘快捷键'**
  String get keyboardShortcutsTitle;

  /// No description provided for @keyboardShortcutsSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'查看 Ledgerly 支持的全部快捷键。'**
  String get keyboardShortcutsSubtitle;

  /// No description provided for @keyboardShortcutsGeneral.
  ///
  /// In zh, this message translates to:
  /// **'通用'**
  String get keyboardShortcutsGeneral;

  /// No description provided for @keyboardShortcutsBookkeeping.
  ///
  /// In zh, this message translates to:
  /// **'记账'**
  String get keyboardShortcutsBookkeeping;

  /// No description provided for @keyboardShortcutsSync.
  ///
  /// In zh, this message translates to:
  /// **'同步'**
  String get keyboardShortcutsSync;

  /// No description provided for @keyboardShortcutsOpenPalette.
  ///
  /// In zh, this message translates to:
  /// **'打开命令面板'**
  String get keyboardShortcutsOpenPalette;

  /// No description provided for @keyboardShortcutsOpenPaletteDescription.
  ///
  /// In zh, this message translates to:
  /// **'跨页面和动作的模糊搜索。'**
  String get keyboardShortcutsOpenPaletteDescription;

  /// No description provided for @keyboardShortcutsCloseDialog.
  ///
  /// In zh, this message translates to:
  /// **'关闭弹窗'**
  String get keyboardShortcutsCloseDialog;

  /// No description provided for @keyboardShortcutsCloseDialogDescription.
  ///
  /// In zh, this message translates to:
  /// **'收起任何打开的弹层。'**
  String get keyboardShortcutsCloseDialogDescription;

  /// No description provided for @keyboardShortcutsNewTransaction.
  ///
  /// In zh, this message translates to:
  /// **'新建流水'**
  String get keyboardShortcutsNewTransaction;

  /// No description provided for @keyboardShortcutsNewTransactionDescription.
  ///
  /// In zh, this message translates to:
  /// **'打开快速记账编辑器。'**
  String get keyboardShortcutsNewTransactionDescription;

  /// No description provided for @keyboardShortcutsTriggerSync.
  ///
  /// In zh, this message translates to:
  /// **'立即同步'**
  String get keyboardShortcutsTriggerSync;

  /// No description provided for @keyboardShortcutsTriggerSyncDescription.
  ///
  /// In zh, this message translates to:
  /// **'在命令面板里触发一次立即同步。'**
  String get keyboardShortcutsTriggerSyncDescription;

  /// No description provided for @commandPaletteTitle.
  ///
  /// In zh, this message translates to:
  /// **'命令面板'**
  String get commandPaletteTitle;

  /// No description provided for @commandPaletteHint.
  ///
  /// In zh, this message translates to:
  /// **'输入命令或搜索…'**
  String get commandPaletteHint;

  /// No description provided for @commandPaletteNoResults.
  ///
  /// In zh, this message translates to:
  /// **'未找到匹配的命令'**
  String get commandPaletteNoResults;

  /// No description provided for @commandPaletteStatus.
  ///
  /// In zh, this message translates to:
  /// **'Esc 关闭 · ↑↓ 选择 · ↵ 执行'**
  String get commandPaletteStatus;

  /// No description provided for @dataGovernanceTitle.
  ///
  /// In zh, this message translates to:
  /// **'数据治理'**
  String get dataGovernanceTitle;

  /// No description provided for @dataGovernanceSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'备份、恢复或清空本机的全部数据'**
  String get dataGovernanceSubtitle;

  /// No description provided for @dataGovernanceBackup.
  ///
  /// In zh, this message translates to:
  /// **'备份'**
  String get dataGovernanceBackup;

  /// No description provided for @dataGovernanceBackupSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'导出全部账本、账户、预算和规则的快照。'**
  String get dataGovernanceBackupSubtitle;

  /// No description provided for @dataGovernanceBackupAction.
  ///
  /// In zh, this message translates to:
  /// **'导出全量快照'**
  String get dataGovernanceBackupAction;

  /// No description provided for @dataGovernanceBackupInProgress.
  ///
  /// In zh, this message translates to:
  /// **'正在导出…'**
  String get dataGovernanceBackupInProgress;

  /// No description provided for @dataGovernanceBackupSuccess.
  ///
  /// In zh, this message translates to:
  /// **'备份已保存到 {path}'**
  String dataGovernanceBackupSuccess(String path);

  /// No description provided for @dataGovernanceBackupShare.
  ///
  /// In zh, this message translates to:
  /// **'分享 / 另存到其他位置'**
  String get dataGovernanceBackupShare;

  /// No description provided for @dataGovernanceRestore.
  ///
  /// In zh, this message translates to:
  /// **'恢复'**
  String get dataGovernanceRestore;

  /// No description provided for @dataGovernanceRestoreSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'选择备份文件，预览后替换或合并到本机数据。'**
  String get dataGovernanceRestoreSubtitle;

  /// No description provided for @dataGovernanceRestoreAction.
  ///
  /// In zh, this message translates to:
  /// **'选择备份文件'**
  String get dataGovernanceRestoreAction;

  /// No description provided for @dataGovernanceRestoreInProgress.
  ///
  /// In zh, this message translates to:
  /// **'正在恢复…'**
  String get dataGovernanceRestoreInProgress;

  /// No description provided for @dataGovernanceRestorePreview.
  ///
  /// In zh, this message translates to:
  /// **'预览'**
  String get dataGovernanceRestorePreview;

  /// No description provided for @dataGovernanceRestorePreviewSummary.
  ///
  /// In zh, this message translates to:
  /// **'{books} 个账本 · {accounts} 个账户 · {transactions} 笔交易 · {entries} 条分录 · {rules} 条周期 · {budgets} 个预算 · {attachments} 个附件 · {merchantRules} 条商户规则'**
  String dataGovernanceRestorePreviewSummary(
      int books,
      int accounts,
      int transactions,
      int entries,
      int rules,
      int budgets,
      int attachments,
      int merchantRules);

  /// No description provided for @dataGovernanceRestorePreviewEmpty.
  ///
  /// In zh, this message translates to:
  /// **'备份里没有任何数据，恢复后本机会变空。'**
  String get dataGovernanceRestorePreviewEmpty;

  /// No description provided for @dataGovernanceRestoreModeReplace.
  ///
  /// In zh, this message translates to:
  /// **'替换本机数据'**
  String get dataGovernanceRestoreModeReplace;

  /// No description provided for @dataGovernanceRestoreModeMerge.
  ///
  /// In zh, this message translates to:
  /// **'合并新账本'**
  String get dataGovernanceRestoreModeMerge;

  /// No description provided for @dataGovernanceRestoreMergeHint.
  ///
  /// In zh, this message translates to:
  /// **'同 ID 且已有数据的账本会整本跳过；仅空占位账本会被替换。'**
  String get dataGovernanceRestoreMergeHint;

  /// No description provided for @dataGovernanceRestoreReplaceAction.
  ///
  /// In zh, this message translates to:
  /// **'替换本机数据'**
  String get dataGovernanceRestoreReplaceAction;

  /// No description provided for @dataGovernanceRestoreMergeAction.
  ///
  /// In zh, this message translates to:
  /// **'合并到本机'**
  String get dataGovernanceRestoreMergeAction;

  /// No description provided for @dataGovernanceRestoreConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认覆盖本机数据？'**
  String get dataGovernanceRestoreConfirmTitle;

  /// No description provided for @dataGovernanceRestoreConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'恢复会覆盖本机的全部账本。已自动写入安全备份到 {path}，出问题可以回滚。'**
  String dataGovernanceRestoreConfirmBody(String path);

  /// No description provided for @dataGovernanceRestoreConfirmMergeTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认合并到本机？'**
  String get dataGovernanceRestoreConfirmMergeTitle;

  /// No description provided for @dataGovernanceRestoreConfirmMergeBody.
  ///
  /// In zh, this message translates to:
  /// **'只会新增账本或替换空占位账本；同 ID 且已有数据的账本会跳过。安全备份已写入 {path}。'**
  String dataGovernanceRestoreConfirmMergeBody(String path);

  /// No description provided for @dataGovernanceRestoreMergeSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已合并 {added} 个新账本，替换 {replaced} 个空账本，跳过 {skipped} 个已有账本。'**
  String dataGovernanceRestoreMergeSuccess(
      int added, int replaced, int skipped);

  /// No description provided for @dataGovernanceRestoreMergeNoChanges.
  ///
  /// In zh, this message translates to:
  /// **'没有可合并的新账本，已有账本保持不变。'**
  String get dataGovernanceRestoreMergeNoChanges;

  /// No description provided for @dataGovernanceRestoreSuccess.
  ///
  /// In zh, this message translates to:
  /// **'恢复完成，正在刷新…'**
  String get dataGovernanceRestoreSuccess;

  /// No description provided for @dataGovernanceRestoreHistory.
  ///
  /// In zh, this message translates to:
  /// **'恢复历史 · {count} 次'**
  String dataGovernanceRestoreHistory(int count);

  /// No description provided for @dataGovernanceRestoreAuditSuccess.
  ///
  /// In zh, this message translates to:
  /// **'成功'**
  String get dataGovernanceRestoreAuditSuccess;

  /// No description provided for @dataGovernanceRestoreAuditFailed.
  ///
  /// In zh, this message translates to:
  /// **'失败'**
  String get dataGovernanceRestoreAuditFailed;

  /// No description provided for @dataGovernanceRestoreAuditBackup.
  ///
  /// In zh, this message translates to:
  /// **'来源备份：{backupId}'**
  String dataGovernanceRestoreAuditBackup(String backupId);

  /// No description provided for @dataGovernanceRestoreAuditSafety.
  ///
  /// In zh, this message translates to:
  /// **'安全备份：{path}'**
  String dataGovernanceRestoreAuditSafety(String path);

  /// No description provided for @dataGovernanceRestoreAuditError.
  ///
  /// In zh, this message translates to:
  /// **'错误：{error}'**
  String dataGovernanceRestoreAuditError(String error);

  /// No description provided for @dataGovernanceRestoreAuditDelete.
  ///
  /// In zh, this message translates to:
  /// **'删除记录和安全备份'**
  String get dataGovernanceRestoreAuditDelete;

  /// No description provided for @dataGovernanceRestoreAuditDeleteConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除恢复记录？'**
  String get dataGovernanceRestoreAuditDeleteConfirmTitle;

  /// No description provided for @dataGovernanceRestoreAuditDeleteConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'将同时删除关联安全备份：{path}'**
  String dataGovernanceRestoreAuditDeleteConfirmBody(String path);

  /// No description provided for @dataGovernanceRestoreAuditDeleteHistoryOnly.
  ///
  /// In zh, this message translates to:
  /// **'这条记录没有关联安全备份，只删除恢复历史。'**
  String get dataGovernanceRestoreAuditDeleteHistoryOnly;

  /// No description provided for @dataGovernanceRestoreAuditDeleteSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已删除恢复记录，释放 {size}。'**
  String dataGovernanceRestoreAuditDeleteSuccess(String size);

  /// No description provided for @dataGovernanceRestoreAuditDeleteFailed.
  ///
  /// In zh, this message translates to:
  /// **'删除恢复记录失败：{error}'**
  String dataGovernanceRestoreAuditDeleteFailed(String error);

  /// No description provided for @dataGovernanceWipe.
  ///
  /// In zh, this message translates to:
  /// **'清空本机数据'**
  String get dataGovernanceWipe;

  /// No description provided for @dataGovernanceWipeSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'删除全部流水、预算、规则和附件，无法撤销。'**
  String get dataGovernanceWipeSubtitle;

  /// No description provided for @dataGovernanceWipeAction.
  ///
  /// In zh, this message translates to:
  /// **'全部清空'**
  String get dataGovernanceWipeAction;

  /// No description provided for @dataGovernanceWipeInProgress.
  ///
  /// In zh, this message translates to:
  /// **'正在清空…'**
  String get dataGovernanceWipeInProgress;

  /// No description provided for @dataGovernanceWipeConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认清空本机的全部数据？'**
  String get dataGovernanceWipeConfirmTitle;

  /// No description provided for @dataGovernanceWipeConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'这会删除本机的全部流水、账户、预算和规则，操作不可撤销。请输入 DELETE 以确认。'**
  String get dataGovernanceWipeConfirmBody;

  /// No description provided for @dataGovernanceWipeConfirmHint.
  ///
  /// In zh, this message translates to:
  /// **'输入 DELETE'**
  String get dataGovernanceWipeConfirmHint;

  /// No description provided for @dataGovernanceWipeConfirmError.
  ///
  /// In zh, this message translates to:
  /// **'请输入大写的 DELETE 确认操作。'**
  String get dataGovernanceWipeConfirmError;

  /// No description provided for @dataGovernanceWipeSuccess.
  ///
  /// In zh, this message translates to:
  /// **'本机数据已清空，正在重启…'**
  String get dataGovernanceWipeSuccess;

  /// No description provided for @dataGovernanceImportFailed.
  ///
  /// In zh, this message translates to:
  /// **'读取备份失败：{error}'**
  String dataGovernanceImportFailed(String error);

  /// No description provided for @dataGovernanceBackupFailed.
  ///
  /// In zh, this message translates to:
  /// **'导出备份失败：{error}'**
  String dataGovernanceBackupFailed(String error);

  /// No description provided for @dataGovernanceWipeFailed.
  ///
  /// In zh, this message translates to:
  /// **'清空本机数据失败：{error}'**
  String dataGovernanceWipeFailed(String error);

  /// No description provided for @dataGovernanceRestoreFailed.
  ///
  /// In zh, this message translates to:
  /// **'恢复失败：{error}'**
  String dataGovernanceRestoreFailed(String error);

  /// No description provided for @dataGovernanceSectionBackup.
  ///
  /// In zh, this message translates to:
  /// **'备份与恢复'**
  String get dataGovernanceSectionBackup;

  /// No description provided for @dataGovernanceSectionDanger.
  ///
  /// In zh, this message translates to:
  /// **'危险操作'**
  String get dataGovernanceSectionDanger;

  /// No description provided for @dataGovernanceStatusTitle.
  ///
  /// In zh, this message translates to:
  /// **'上次备份'**
  String get dataGovernanceStatusTitle;

  /// No description provided for @dataGovernanceStatusNever.
  ///
  /// In zh, this message translates to:
  /// **'从未备份'**
  String get dataGovernanceStatusNever;

  /// No description provided for @dataGovernanceStatusRecent.
  ///
  /// In zh, this message translates to:
  /// **'{ago} 之前'**
  String dataGovernanceStatusRecent(String ago);

  /// No description provided for @dataGovernanceStatusAt.
  ///
  /// In zh, this message translates to:
  /// **'{date} {time}'**
  String dataGovernanceStatusAt(String date, String time);

  /// No description provided for @dataGovernanceStaleBannerTitle.
  ///
  /// In zh, this message translates to:
  /// **'距离上次备份已 {days} 天'**
  String dataGovernanceStaleBannerTitle(int days);

  /// No description provided for @dataGovernanceStaleBannerAction.
  ///
  /// In zh, this message translates to:
  /// **'立即备份'**
  String get dataGovernanceStaleBannerAction;

  /// No description provided for @dataGovernanceSelectBooks.
  ///
  /// In zh, this message translates to:
  /// **'选择账本'**
  String get dataGovernanceSelectBooks;

  /// No description provided for @dataGovernanceSelectBooksHint.
  ///
  /// In zh, this message translates to:
  /// **'不选 = 导出全部'**
  String get dataGovernanceSelectBooksHint;

  /// No description provided for @dataGovernanceExportAll.
  ///
  /// In zh, this message translates to:
  /// **'导出全部账本（{n}）'**
  String dataGovernanceExportAll(int n);

  /// No description provided for @dataGovernanceExportSelected.
  ///
  /// In zh, this message translates to:
  /// **'导出 {n} 个账本'**
  String dataGovernanceExportSelected(int n);

  /// No description provided for @dataGovernanceStatusAttachments.
  ///
  /// In zh, this message translates to:
  /// **'{n} 个附件 · {size}'**
  String dataGovernanceStatusAttachments(int n, String size);

  /// No description provided for @dataGovernanceAttachmentSizeBytes.
  ///
  /// In zh, this message translates to:
  /// **'{size} MB'**
  String dataGovernanceAttachmentSizeBytes(String size);

  /// No description provided for @dataGovernanceRestoreAttachmentsV2.
  ///
  /// In zh, this message translates to:
  /// **'本次恢复将一并导入 {n} 个附件'**
  String dataGovernanceRestoreAttachmentsV2(int n);

  /// No description provided for @dataGovernanceRestoreNoAttachmentsV1.
  ///
  /// In zh, this message translates to:
  /// **'该备份是 schema v1，不含附件二进制。'**
  String get dataGovernanceRestoreNoAttachmentsV1;

  /// No description provided for @dataGovernanceEncryptWithPassword.
  ///
  /// In zh, this message translates to:
  /// **'使用密码加密'**
  String get dataGovernanceEncryptWithPassword;

  /// No description provided for @dataGovernancePasswordHint.
  ///
  /// In zh, this message translates to:
  /// **'至少 8 位；丢失将无法恢复备份'**
  String get dataGovernancePasswordHint;

  /// No description provided for @dataGovernancePasswordConfirmHint.
  ///
  /// In zh, this message translates to:
  /// **'再次输入密码'**
  String get dataGovernancePasswordConfirmHint;

  /// No description provided for @dataGovernancePasswordMismatch.
  ///
  /// In zh, this message translates to:
  /// **'两次输入的密码不一致'**
  String get dataGovernancePasswordMismatch;

  /// No description provided for @dataGovernancePasswordTooShort.
  ///
  /// In zh, this message translates to:
  /// **'密码至少 8 位'**
  String get dataGovernancePasswordTooShort;

  /// No description provided for @dataGovernanceExportEncryptedAll.
  ///
  /// In zh, this message translates to:
  /// **'导出加密的全部账本（{n}）'**
  String dataGovernanceExportEncryptedAll(int n);

  /// No description provided for @dataGovernanceExportEncryptedSelected.
  ///
  /// In zh, this message translates to:
  /// **'导出加密的 {n} 个账本'**
  String dataGovernanceExportEncryptedSelected(int n);

  /// No description provided for @dataGovernanceUnlockPrompt.
  ///
  /// In zh, this message translates to:
  /// **'输入备份密码'**
  String get dataGovernanceUnlockPrompt;

  /// No description provided for @dataGovernanceUnlockWrongPassword.
  ///
  /// In zh, this message translates to:
  /// **'密码错误，请重试'**
  String get dataGovernanceUnlockWrongPassword;

  /// No description provided for @dataGovernanceUnlockLockedFor.
  ///
  /// In zh, this message translates to:
  /// **'输入锁定，{seconds} 秒后重试'**
  String dataGovernanceUnlockLockedFor(int seconds);

  /// No description provided for @dataGovernanceRestoreLegacyUnencrypted.
  ///
  /// In zh, this message translates to:
  /// **'该备份未加密（schema v2）'**
  String get dataGovernanceRestoreLegacyUnencrypted;

  /// No description provided for @dataGovernanceRestoreLegacyUnencryptedDetail.
  ///
  /// In zh, this message translates to:
  /// **'建议使用带密码的加密备份来保护敏感财务数据'**
  String get dataGovernanceRestoreLegacyUnencryptedDetail;

  /// No description provided for @dataGovernanceStatusEncrypted.
  ///
  /// In zh, this message translates to:
  /// **'密码保护'**
  String get dataGovernanceStatusEncrypted;

  /// No description provided for @dataGovernanceEncryptLostPasswordWarning.
  ///
  /// In zh, this message translates to:
  /// **'密码丢失将无法恢复，请妥善保管'**
  String get dataGovernanceEncryptLostPasswordWarning;

  /// No description provided for @dataGovernanceIncrementalBackup.
  ///
  /// In zh, this message translates to:
  /// **'增量备份'**
  String get dataGovernanceIncrementalBackup;

  /// No description provided for @dataGovernanceIncrementalBackupHint.
  ///
  /// In zh, this message translates to:
  /// **'只记录本机基础备份后的变化；恢复时需要保留基础文件'**
  String get dataGovernanceIncrementalBackupHint;

  /// No description provided for @dataGovernanceIncrementalEncryptedDisabled.
  ///
  /// In zh, this message translates to:
  /// **'增量备份不加密；加密导出始终生成完整备份'**
  String get dataGovernanceIncrementalEncryptedDisabled;

  /// No description provided for @dataGovernanceStatusIncremental.
  ///
  /// In zh, this message translates to:
  /// **'增量备份 · 需要本机基础文件'**
  String get dataGovernanceStatusIncremental;

  /// No description provided for @dataGovernanceLocalBackups.
  ///
  /// In zh, this message translates to:
  /// **'本机备份 {count} 份 · {size}'**
  String dataGovernanceLocalBackups(int count, String size);

  /// No description provided for @dataGovernanceCleanupBackups.
  ///
  /// In zh, this message translates to:
  /// **'清理旧备份'**
  String get dataGovernanceCleanupBackups;

  /// No description provided for @dataGovernanceCleanupSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'保护手工备份、基础备份和最近备份；自动备份保留最新 3 份。'**
  String get dataGovernanceCleanupSubtitle;

  /// No description provided for @dataGovernanceArtifactListTitle.
  ///
  /// In zh, this message translates to:
  /// **'备份文件'**
  String get dataGovernanceArtifactListTitle;

  /// No description provided for @dataGovernanceArtifactActions.
  ///
  /// In zh, this message translates to:
  /// **'备份操作'**
  String get dataGovernanceArtifactActions;

  /// No description provided for @dataGovernanceArtifactKindFull.
  ///
  /// In zh, this message translates to:
  /// **'完整'**
  String get dataGovernanceArtifactKindFull;

  /// No description provided for @dataGovernanceArtifactKindIncremental.
  ///
  /// In zh, this message translates to:
  /// **'增量'**
  String get dataGovernanceArtifactKindIncremental;

  /// No description provided for @dataGovernanceArtifactKindEncrypted.
  ///
  /// In zh, this message translates to:
  /// **'加密'**
  String get dataGovernanceArtifactKindEncrypted;

  /// No description provided for @dataGovernanceArtifactSourceManual.
  ///
  /// In zh, this message translates to:
  /// **'手工'**
  String get dataGovernanceArtifactSourceManual;

  /// No description provided for @dataGovernanceArtifactSourceAutomatic.
  ///
  /// In zh, this message translates to:
  /// **'自动'**
  String get dataGovernanceArtifactSourceAutomatic;

  /// No description provided for @dataGovernanceArtifactSourceSafety.
  ///
  /// In zh, this message translates to:
  /// **'恢复前'**
  String get dataGovernanceArtifactSourceSafety;

  /// No description provided for @dataGovernanceArtifactCurrentBase.
  ///
  /// In zh, this message translates to:
  /// **'当前基础'**
  String get dataGovernanceArtifactCurrentBase;

  /// No description provided for @dataGovernanceArtifactLatest.
  ///
  /// In zh, this message translates to:
  /// **'最近备份'**
  String get dataGovernanceArtifactLatest;

  /// No description provided for @dataGovernanceArtifactShare.
  ///
  /// In zh, this message translates to:
  /// **'分享'**
  String get dataGovernanceArtifactShare;

  /// No description provided for @dataGovernanceArtifactDrill.
  ///
  /// In zh, this message translates to:
  /// **'恢复演练'**
  String get dataGovernanceArtifactDrill;

  /// No description provided for @dataGovernanceArtifactRotate.
  ///
  /// In zh, this message translates to:
  /// **'更改密码'**
  String get dataGovernanceArtifactRotate;

  /// No description provided for @dataGovernanceArtifactRestore.
  ///
  /// In zh, this message translates to:
  /// **'加载到恢复预览'**
  String get dataGovernanceArtifactRestore;

  /// No description provided for @dataGovernanceArtifactDelete.
  ///
  /// In zh, this message translates to:
  /// **'删除此备份'**
  String get dataGovernanceArtifactDelete;

  /// No description provided for @dataGovernanceArtifactUnlockPrompt.
  ///
  /// In zh, this message translates to:
  /// **'输入该备份的密码'**
  String get dataGovernanceArtifactUnlockPrompt;

  /// No description provided for @dataGovernanceArtifactRotateTitle.
  ///
  /// In zh, this message translates to:
  /// **'更改备份密码'**
  String get dataGovernanceArtifactRotateTitle;

  /// No description provided for @dataGovernanceArtifactRotateOldPassword.
  ///
  /// In zh, this message translates to:
  /// **'旧密码'**
  String get dataGovernanceArtifactRotateOldPassword;

  /// No description provided for @dataGovernanceArtifactRotateNewPassword.
  ///
  /// In zh, this message translates to:
  /// **'新密码'**
  String get dataGovernanceArtifactRotateNewPassword;

  /// No description provided for @dataGovernanceArtifactRotateConfirmPassword.
  ///
  /// In zh, this message translates to:
  /// **'确认新密码'**
  String get dataGovernanceArtifactRotateConfirmPassword;

  /// No description provided for @dataGovernanceArtifactRotateSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已生成新密码备份并保留原文件：{path}（{size}）'**
  String dataGovernanceArtifactRotateSuccess(String path, String size);

  /// No description provided for @dataGovernanceArtifactRestoreLoaded.
  ///
  /// In zh, this message translates to:
  /// **'已加载到恢复预览，请向下确认恢复模式。'**
  String get dataGovernanceArtifactRestoreLoaded;

  /// No description provided for @dataGovernanceArtifactLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'读取备份失败：{error}'**
  String dataGovernanceArtifactLoadFailed(String error);

  /// No description provided for @dataGovernanceArtifactDeleteConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除备份文件？'**
  String get dataGovernanceArtifactDeleteConfirmTitle;

  /// No description provided for @dataGovernanceArtifactDeleteConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'将从本机删除：{path}'**
  String dataGovernanceArtifactDeleteConfirmBody(String path);

  /// No description provided for @dataGovernanceArtifactDeleteSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已删除备份，释放 {size}。'**
  String dataGovernanceArtifactDeleteSuccess(String size);

  /// No description provided for @dataGovernanceArtifactDeleteFailed.
  ///
  /// In zh, this message translates to:
  /// **'删除备份失败：{error}'**
  String dataGovernanceArtifactDeleteFailed(String error);

  /// No description provided for @dataGovernanceCleanupConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认清理旧自动备份？'**
  String get dataGovernanceCleanupConfirmTitle;

  /// No description provided for @dataGovernanceCleanupConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'手工导出以及增量恢复所依赖的基础备份不会被删除。'**
  String get dataGovernanceCleanupConfirmBody;

  /// No description provided for @dataGovernanceCleanupSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已清理 {count} 份备份，释放 {size}。'**
  String dataGovernanceCleanupSuccess(int count, String size);

  /// No description provided for @dataGovernanceCleanupPartial.
  ///
  /// In zh, this message translates to:
  /// **'已清理 {count} 份备份并释放 {size}；{failed} 份删除失败。'**
  String dataGovernanceCleanupPartial(int count, String size, int failed);

  /// No description provided for @dataGovernanceCleanupNoChanges.
  ///
  /// In zh, this message translates to:
  /// **'没有需要清理的旧备份。'**
  String get dataGovernanceCleanupNoChanges;

  /// No description provided for @dataGovernanceCleanupFailed.
  ///
  /// In zh, this message translates to:
  /// **'清理备份失败：{error}'**
  String dataGovernanceCleanupFailed(String error);

  /// No description provided for @dataGovernanceConsolidateBackup.
  ///
  /// In zh, this message translates to:
  /// **'生成便携备份'**
  String get dataGovernanceConsolidateBackup;

  /// No description provided for @dataGovernanceConsolidatePasswordTitle.
  ///
  /// In zh, this message translates to:
  /// **'设置便携备份密码'**
  String get dataGovernanceConsolidatePasswordTitle;

  /// No description provided for @dataGovernanceConsolidatePasswordBody.
  ///
  /// In zh, this message translates to:
  /// **'可选设置密码；留空将生成未加密备份。'**
  String get dataGovernanceConsolidatePasswordBody;

  /// No description provided for @dataGovernanceConsolidatePasswordLabel.
  ///
  /// In zh, this message translates to:
  /// **'备份密码（可选）'**
  String get dataGovernanceConsolidatePasswordLabel;

  /// No description provided for @dataGovernanceConsolidatePasswordConfirm.
  ///
  /// In zh, this message translates to:
  /// **'确认备份密码'**
  String get dataGovernanceConsolidatePasswordConfirm;

  /// No description provided for @dataGovernanceConsolidateSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已生成便携备份：{path}（{size}）'**
  String dataGovernanceConsolidateSuccess(String path, String size);

  /// No description provided for @dataGovernanceConsolidateNoChanges.
  ///
  /// In zh, this message translates to:
  /// **'最近一次已是独立的完整备份。'**
  String get dataGovernanceConsolidateNoChanges;

  /// No description provided for @dataGovernanceConsolidateFailed.
  ///
  /// In zh, this message translates to:
  /// **'生成便携备份失败：{error}'**
  String dataGovernanceConsolidateFailed(String error);

  /// No description provided for @dataGovernanceVerifyBackups.
  ///
  /// In zh, this message translates to:
  /// **'检查完整性'**
  String get dataGovernanceVerifyBackups;

  /// No description provided for @dataGovernanceVerifyNoBackups.
  ///
  /// In zh, this message translates to:
  /// **'本机没有可检查的备份。'**
  String get dataGovernanceVerifyNoBackups;

  /// No description provided for @dataGovernanceVerifyAllHealthy.
  ///
  /// In zh, this message translates to:
  /// **'已检查 {count} 份备份，全部正常。'**
  String dataGovernanceVerifyAllHealthy(int count);

  /// No description provided for @dataGovernanceVerifyIssuesTitle.
  ///
  /// In zh, this message translates to:
  /// **'备份完整性异常'**
  String get dataGovernanceVerifyIssuesTitle;

  /// No description provided for @dataGovernanceVerifyIssueSummary.
  ///
  /// In zh, this message translates to:
  /// **'{healthy} 份正常 · {missing} 份缺失 · {corrupted} 份损坏'**
  String dataGovernanceVerifyIssueSummary(
      int healthy, int missing, int corrupted);

  /// No description provided for @dataGovernanceVerifyMissing.
  ///
  /// In zh, this message translates to:
  /// **'文件不存在'**
  String get dataGovernanceVerifyMissing;

  /// No description provided for @dataGovernanceVerifyCorrupted.
  ///
  /// In zh, this message translates to:
  /// **'文件已损坏'**
  String get dataGovernanceVerifyCorrupted;

  /// No description provided for @dataGovernanceVerifyFailed.
  ///
  /// In zh, this message translates to:
  /// **'检查备份失败：{error}'**
  String dataGovernanceVerifyFailed(String error);

  /// No description provided for @dataGovernanceRecoveryDrill.
  ///
  /// In zh, this message translates to:
  /// **'恢复演练'**
  String get dataGovernanceRecoveryDrill;

  /// No description provided for @dataGovernanceRecoveryDrillPasswordTitle.
  ///
  /// In zh, this message translates to:
  /// **'输入密码以演练恢复'**
  String get dataGovernanceRecoveryDrillPasswordTitle;

  /// No description provided for @dataGovernanceRecoveryDrillSuccessTitle.
  ///
  /// In zh, this message translates to:
  /// **'恢复演练通过'**
  String get dataGovernanceRecoveryDrillSuccessTitle;

  /// No description provided for @dataGovernanceRecoveryDrillSuccess.
  ///
  /// In zh, this message translates to:
  /// **'已成功合成或解密备份：{books} 个账本、{transactions} 笔流水、{attachments} 个附件。'**
  String dataGovernanceRecoveryDrillSuccess(
      int books, int transactions, int attachments);

  /// No description provided for @dataGovernanceRecoveryDrillSuccessBody.
  ///
  /// In zh, this message translates to:
  /// **'演练仅读取备份，不会修改本机数据。'**
  String get dataGovernanceRecoveryDrillSuccessBody;

  /// No description provided for @dataGovernanceRecoveryDrillPath.
  ///
  /// In zh, this message translates to:
  /// **'备份路径：{path}'**
  String dataGovernanceRecoveryDrillPath(String path);

  /// No description provided for @dataGovernanceRecoveryDrillFailed.
  ///
  /// In zh, this message translates to:
  /// **'恢复演练失败：{error}'**
  String dataGovernanceRecoveryDrillFailed(String error);

  /// No description provided for @dataGovernanceHealthRecoveryDrillNever.
  ///
  /// In zh, this message translates to:
  /// **'恢复演练：尚未执行'**
  String get dataGovernanceHealthRecoveryDrillNever;

  /// No description provided for @dataGovernanceHealthRecoveryDrillSuccess.
  ///
  /// In zh, this message translates to:
  /// **'最近恢复演练通过：{date}'**
  String dataGovernanceHealthRecoveryDrillSuccess(String date);

  /// No description provided for @dataGovernanceHealthRecoveryDrillFailed.
  ///
  /// In zh, this message translates to:
  /// **'最近恢复演练失败：{date}'**
  String dataGovernanceHealthRecoveryDrillFailed(String date);

  /// No description provided for @dataGovernanceHealthTitle.
  ///
  /// In zh, this message translates to:
  /// **'备份策略健康'**
  String get dataGovernanceHealthTitle;

  /// No description provided for @dataGovernanceHealthChecking.
  ///
  /// In zh, this message translates to:
  /// **'检查中…'**
  String get dataGovernanceHealthChecking;

  /// No description provided for @dataGovernanceHealthHealthy.
  ///
  /// In zh, this message translates to:
  /// **'健康'**
  String get dataGovernanceHealthHealthy;

  /// No description provided for @dataGovernanceHealthWarning.
  ///
  /// In zh, this message translates to:
  /// **'需要关注'**
  String get dataGovernanceHealthWarning;

  /// No description provided for @dataGovernanceHealthCritical.
  ///
  /// In zh, this message translates to:
  /// **'存在风险'**
  String get dataGovernanceHealthCritical;

  /// No description provided for @dataGovernanceHealthNoIssues.
  ///
  /// In zh, this message translates to:
  /// **'备份策略当前正常。'**
  String get dataGovernanceHealthNoIssues;

  /// No description provided for @dataGovernanceHealthRefresh.
  ///
  /// In zh, this message translates to:
  /// **'重新检查'**
  String get dataGovernanceHealthRefresh;

  /// No description provided for @dataGovernanceHealthSummary.
  ///
  /// In zh, this message translates to:
  /// **'备份目录 {count} 份 · 下次计划 {nextDue}'**
  String dataGovernanceHealthSummary(int count, String nextDue);

  /// No description provided for @dataGovernanceHealthNotScheduled.
  ///
  /// In zh, this message translates to:
  /// **'未启用'**
  String get dataGovernanceHealthNotScheduled;

  /// No description provided for @dataGovernanceHealthIssueNoBackup.
  ///
  /// In zh, this message translates to:
  /// **'尚无本机备份。'**
  String get dataGovernanceHealthIssueNoBackup;

  /// No description provided for @dataGovernanceHealthIssueStale.
  ///
  /// In zh, this message translates to:
  /// **'最近备份已过去 {days} 天。'**
  String dataGovernanceHealthIssueStale(int days);

  /// No description provided for @dataGovernanceHealthIssueAutoDisabled.
  ///
  /// In zh, this message translates to:
  /// **'自动备份未启用。'**
  String get dataGovernanceHealthIssueAutoDisabled;

  /// No description provided for @dataGovernanceHealthIssuePasswordMissing.
  ///
  /// In zh, this message translates to:
  /// **'加密自动备份缺少可用密码。'**
  String get dataGovernanceHealthIssuePasswordMissing;

  /// No description provided for @dataGovernanceHealthIssueSecureStorage.
  ///
  /// In zh, this message translates to:
  /// **'系统安全存储当前不可用。'**
  String get dataGovernanceHealthIssueSecureStorage;

  /// No description provided for @dataGovernanceHealthIssueVerificationFailed.
  ///
  /// In zh, this message translates to:
  /// **'备份目录完整性检查失败。'**
  String get dataGovernanceHealthIssueVerificationFailed;

  /// No description provided for @dataGovernanceHealthIssueMissing.
  ///
  /// In zh, this message translates to:
  /// **'{count} 份备份文件缺失。'**
  String dataGovernanceHealthIssueMissing(int count);

  /// No description provided for @dataGovernanceHealthIssueCorrupted.
  ///
  /// In zh, this message translates to:
  /// **'{count} 份备份文件损坏。'**
  String dataGovernanceHealthIssueCorrupted(int count);

  /// No description provided for @dataGovernanceHealthIssueNotCataloged.
  ///
  /// In zh, this message translates to:
  /// **'最近备份未登记到本机目录。'**
  String get dataGovernanceHealthIssueNotCataloged;

  /// No description provided for @dataGovernanceHealthIssueLatestIncremental.
  ///
  /// In zh, this message translates to:
  /// **'最近备份是仅本机可恢复的增量文件。'**
  String get dataGovernanceHealthIssueLatestIncremental;

  /// No description provided for @dataGovernanceHealthIssueBaseMissing.
  ///
  /// In zh, this message translates to:
  /// **'增量恢复所需的 base 不在备份目录中。'**
  String get dataGovernanceHealthIssueBaseMissing;

  /// No description provided for @dataGovernanceHealthIssueRestoreFailed.
  ///
  /// In zh, this message translates to:
  /// **'最近一次恢复操作失败，请检查恢复历史。'**
  String get dataGovernanceHealthIssueRestoreFailed;

  /// No description provided for @dataGovernanceHealthIssueExternalUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'外部备份目录当前不可用。'**
  String get dataGovernanceHealthIssueExternalUnavailable;

  /// No description provided for @dataGovernanceHealthIssueMirrorFailed.
  ///
  /// In zh, this message translates to:
  /// **'最近备份尚未成功镜像到外部目录。'**
  String get dataGovernanceHealthIssueMirrorFailed;

  /// No description provided for @dataGovernanceHealthIssueMirrorMissing.
  ///
  /// In zh, this message translates to:
  /// **'{count} 份外部镜像缺失。'**
  String dataGovernanceHealthIssueMirrorMissing(int count);

  /// No description provided for @dataGovernanceHealthIssueMirrorCorrupted.
  ///
  /// In zh, this message translates to:
  /// **'{count} 份外部镜像损坏。'**
  String dataGovernanceHealthIssueMirrorCorrupted(int count);

  /// No description provided for @dataGovernanceHealthIssueMirrorExtra.
  ///
  /// In zh, this message translates to:
  /// **'外部目录有 {count} 份未登记备份。'**
  String dataGovernanceHealthIssueMirrorExtra(int count);

  /// No description provided for @dataGovernanceHealthIssueRecoveryDrillNever.
  ///
  /// In zh, this message translates to:
  /// **'当前备份策略尚未完成恢复演练。'**
  String get dataGovernanceHealthIssueRecoveryDrillNever;

  /// No description provided for @dataGovernanceHealthIssueRecoveryDrillFailed.
  ///
  /// In zh, this message translates to:
  /// **'最近一次恢复演练失败，请重新执行。'**
  String get dataGovernanceHealthIssueRecoveryDrillFailed;

  /// No description provided for @dataGovernanceHealthIssueRecoveryDrillStale.
  ///
  /// In zh, this message translates to:
  /// **'上次成功恢复演练已过去 {days} 天。'**
  String dataGovernanceHealthIssueRecoveryDrillStale(int days);

  /// No description provided for @dataGovernanceHealthActionBackup.
  ///
  /// In zh, this message translates to:
  /// **'立即备份'**
  String get dataGovernanceHealthActionBackup;

  /// No description provided for @dataGovernanceHealthActionEnableAuto.
  ///
  /// In zh, this message translates to:
  /// **'启用自动备份'**
  String get dataGovernanceHealthActionEnableAuto;

  /// No description provided for @dataGovernanceHealthActionPassword.
  ///
  /// In zh, this message translates to:
  /// **'设置自动备份密码'**
  String get dataGovernanceHealthActionPassword;

  /// No description provided for @dataGovernanceHealthActionInspect.
  ///
  /// In zh, this message translates to:
  /// **'检查备份文件'**
  String get dataGovernanceHealthActionInspect;

  /// No description provided for @dataGovernanceHealthActionExternalDirectory.
  ///
  /// In zh, this message translates to:
  /// **'检查外部备份目录'**
  String get dataGovernanceHealthActionExternalDirectory;

  /// No description provided for @dataGovernanceHealthActionRecoveryDrill.
  ///
  /// In zh, this message translates to:
  /// **'执行恢复演练'**
  String get dataGovernanceHealthActionRecoveryDrill;

  /// No description provided for @dataGovernanceHealthExportReport.
  ///
  /// In zh, this message translates to:
  /// **'导出治理报告'**
  String get dataGovernanceHealthExportReport;

  /// No description provided for @dataGovernanceHealthReportJson.
  ///
  /// In zh, this message translates to:
  /// **'JSON 完整报告'**
  String get dataGovernanceHealthReportJson;

  /// No description provided for @dataGovernanceHealthReportCsv.
  ///
  /// In zh, this message translates to:
  /// **'CSV 摘要'**
  String get dataGovernanceHealthReportCsv;

  /// No description provided for @dataGovernanceHealthReportExported.
  ///
  /// In zh, this message translates to:
  /// **'治理报告已生成：{path}'**
  String dataGovernanceHealthReportExported(String path);

  /// No description provided for @dataGovernanceHealthReportFailed.
  ///
  /// In zh, this message translates to:
  /// **'导出治理报告失败：{error}'**
  String dataGovernanceHealthReportFailed(String error);

  /// No description provided for @dataGovernanceAutoBackup.
  ///
  /// In zh, this message translates to:
  /// **'自动备份'**
  String get dataGovernanceAutoBackup;

  /// No description provided for @dataGovernanceAutoBackupSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'打开应用时检查；到期则写入本地快照'**
  String get dataGovernanceAutoBackupSubtitle;

  /// No description provided for @dataGovernanceAutoBackupWarning.
  ///
  /// In zh, this message translates to:
  /// **'自动备份不加密。敏感账本请继续使用密码导出。'**
  String get dataGovernanceAutoBackupWarning;

  /// No description provided for @dataGovernanceAutoEncrypt.
  ///
  /// In zh, this message translates to:
  /// **'加密自动备份'**
  String get dataGovernanceAutoEncrypt;

  /// No description provided for @dataGovernanceAutoEncryptEnabled.
  ///
  /// In zh, this message translates to:
  /// **'密码保存在系统安全存储中；每次生成独立加密全量'**
  String get dataGovernanceAutoEncryptEnabled;

  /// No description provided for @dataGovernanceAutoEncryptDisabled.
  ///
  /// In zh, this message translates to:
  /// **'关闭时自动备份继续使用明文增量'**
  String get dataGovernanceAutoEncryptDisabled;

  /// No description provided for @dataGovernanceAutoEncryptWarning.
  ///
  /// In zh, this message translates to:
  /// **'密码保存在系统安全存储中；忘记密码将无法恢复自动备份。'**
  String get dataGovernanceAutoEncryptWarning;

  /// No description provided for @dataGovernanceAutoEncryptPasswordTitle.
  ///
  /// In zh, this message translates to:
  /// **'设置自动备份密码'**
  String get dataGovernanceAutoEncryptPasswordTitle;

  /// No description provided for @dataGovernanceAutoEncryptPasswordBody.
  ///
  /// In zh, this message translates to:
  /// **'密码将保存在系统安全存储中，仅用于自动备份加密。'**
  String get dataGovernanceAutoEncryptPasswordBody;

  /// No description provided for @dataGovernanceAutoEncryptPasswordLabel.
  ///
  /// In zh, this message translates to:
  /// **'自动备份密码'**
  String get dataGovernanceAutoEncryptPasswordLabel;

  /// No description provided for @dataGovernanceAutoEncryptPasswordConfirm.
  ///
  /// In zh, this message translates to:
  /// **'确认自动备份密码'**
  String get dataGovernanceAutoEncryptPasswordConfirm;

  /// No description provided for @dataGovernanceAutoEncryptNeedsPassword.
  ///
  /// In zh, this message translates to:
  /// **'加密自动备份缺少密码，本次未生成备份。'**
  String get dataGovernanceAutoEncryptNeedsPassword;

  /// No description provided for @dataGovernanceAutoEncryptUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'系统安全存储不可用，本次未生成备份。'**
  String get dataGovernanceAutoEncryptUnavailable;

  /// No description provided for @dataGovernanceAutoEncryptFailed.
  ///
  /// In zh, this message translates to:
  /// **'保存自动备份密码失败：{error}'**
  String dataGovernanceAutoEncryptFailed(String error);

  /// No description provided for @dataGovernanceExternalBackupDirectory.
  ///
  /// In zh, this message translates to:
  /// **'外部备份目录'**
  String get dataGovernanceExternalBackupDirectory;

  /// No description provided for @dataGovernanceExternalBackupNotConfigured.
  ///
  /// In zh, this message translates to:
  /// **'未配置；备份仅保存在本机应用目录'**
  String get dataGovernanceExternalBackupNotConfigured;

  /// No description provided for @dataGovernanceExternalBackupChoose.
  ///
  /// In zh, this message translates to:
  /// **'选择目录'**
  String get dataGovernanceExternalBackupChoose;

  /// No description provided for @dataGovernanceExternalBackupClear.
  ///
  /// In zh, this message translates to:
  /// **'移除外部目录'**
  String get dataGovernanceExternalBackupClear;

  /// No description provided for @dataGovernanceExternalBackupMirrorNow.
  ///
  /// In zh, this message translates to:
  /// **'立即镜像'**
  String get dataGovernanceExternalBackupMirrorNow;

  /// No description provided for @dataGovernanceExternalBackupVerify.
  ///
  /// In zh, this message translates to:
  /// **'检查镜像'**
  String get dataGovernanceExternalBackupVerify;

  /// No description provided for @dataGovernanceExternalBackupVerifyHealthy.
  ///
  /// In zh, this message translates to:
  /// **'{count} 份外部镜像正常。'**
  String dataGovernanceExternalBackupVerifyHealthy(int count);

  /// No description provided for @dataGovernanceExternalBackupVerifyIssuesTitle.
  ///
  /// In zh, this message translates to:
  /// **'外部镜像异常'**
  String get dataGovernanceExternalBackupVerifyIssuesTitle;

  /// No description provided for @dataGovernanceExternalBackupVerifyIssueSummary.
  ///
  /// In zh, this message translates to:
  /// **'{healthy} 份正常 · {missing} 份缺失 · {corrupted} 份损坏 · {extra} 份额外文件'**
  String dataGovernanceExternalBackupVerifyIssueSummary(
      int healthy, int missing, int corrupted, int extra);

  /// No description provided for @dataGovernanceExternalBackupVerifyMissing.
  ///
  /// In zh, this message translates to:
  /// **'外部副本缺失'**
  String get dataGovernanceExternalBackupVerifyMissing;

  /// No description provided for @dataGovernanceExternalBackupVerifyCorrupted.
  ///
  /// In zh, this message translates to:
  /// **'外部副本大小或 SHA-256 不一致'**
  String get dataGovernanceExternalBackupVerifyCorrupted;

  /// No description provided for @dataGovernanceExternalBackupVerifyExtra.
  ///
  /// In zh, this message translates to:
  /// **'外部文件未登记到本机目录'**
  String get dataGovernanceExternalBackupVerifyExtra;

  /// No description provided for @dataGovernanceExternalBackupVerifyFailed.
  ///
  /// In zh, this message translates to:
  /// **'检查外部镜像失败：{error}'**
  String dataGovernanceExternalBackupVerifyFailed(String error);

  /// No description provided for @dataGovernanceExternalBackupImport.
  ///
  /// In zh, this message translates to:
  /// **'导入本机'**
  String get dataGovernanceExternalBackupImport;

  /// No description provided for @dataGovernanceExternalBackupImported.
  ///
  /// In zh, this message translates to:
  /// **'已导入外部备份：{backupId}'**
  String dataGovernanceExternalBackupImported(String backupId);

  /// No description provided for @dataGovernanceExternalBackupImportFailed.
  ///
  /// In zh, this message translates to:
  /// **'导入外部备份失败：{error}'**
  String dataGovernanceExternalBackupImportFailed(String error);

  /// No description provided for @dataGovernanceExternalBackupSelected.
  ///
  /// In zh, this message translates to:
  /// **'目录已设置：镜像 {mirrored} 份，失败 {failed} 份。'**
  String dataGovernanceExternalBackupSelected(int mirrored, int failed);

  /// No description provided for @dataGovernanceExternalBackupMirrorResult.
  ///
  /// In zh, this message translates to:
  /// **'外部镜像完成：成功 {mirrored} 份，失败 {failed} 份。'**
  String dataGovernanceExternalBackupMirrorResult(int mirrored, int failed);

  /// No description provided for @dataGovernanceExternalBackupMirrorFailed.
  ///
  /// In zh, this message translates to:
  /// **'外部镜像失败：{error}'**
  String dataGovernanceExternalBackupMirrorFailed(String error);

  /// No description provided for @dataGovernanceArtifactMirrored.
  ///
  /// In zh, this message translates to:
  /// **'已镜像'**
  String get dataGovernanceArtifactMirrored;

  /// No description provided for @dataGovernanceArtifactMirrorFailed.
  ///
  /// In zh, this message translates to:
  /// **'镜像失败'**
  String get dataGovernanceArtifactMirrorFailed;

  /// No description provided for @dataGovernanceAutoIntervalDays.
  ///
  /// In zh, this message translates to:
  /// **'{n} 天'**
  String dataGovernanceAutoIntervalDays(int n);

  /// No description provided for @aiChatTitle.
  ///
  /// In zh, this message translates to:
  /// **'AI 对话'**
  String get aiChatTitle;

  /// No description provided for @aiChatSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'只读取当前账本，统计由本地工具计算'**
  String get aiChatSubtitle;

  /// No description provided for @aiChatNewConversation.
  ///
  /// In zh, this message translates to:
  /// **'新对话'**
  String get aiChatNewConversation;

  /// No description provided for @aiChatHistory.
  ///
  /// In zh, this message translates to:
  /// **'历史对话'**
  String get aiChatHistory;

  /// No description provided for @aiChatDeleteConversation.
  ///
  /// In zh, this message translates to:
  /// **'删除当前对话'**
  String get aiChatDeleteConversation;

  /// No description provided for @aiChatClearAll.
  ///
  /// In zh, this message translates to:
  /// **'清空全部对话'**
  String get aiChatClearAll;

  /// No description provided for @aiChatDeleteConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除当前对话？'**
  String get aiChatDeleteConfirmTitle;

  /// No description provided for @aiChatDeleteConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'只会删除本机上的对话和工具结果，不影响账本流水。'**
  String get aiChatDeleteConfirmBody;

  /// No description provided for @aiChatClearAllConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'清空全部对话？'**
  String get aiChatClearAllConfirmTitle;

  /// No description provided for @aiChatClearAllConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'只会删除本机上的 AI 对话，不影响账本、预算或同步数据。'**
  String get aiChatClearAllConfirmBody;

  /// No description provided for @aiChatEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'问问你的账本'**
  String get aiChatEmptyTitle;

  /// No description provided for @aiChatEmptyBody.
  ///
  /// In zh, this message translates to:
  /// **'金额和统计由本地数据计算。涉及记账时只会生成草稿，确认后才写入。'**
  String get aiChatEmptyBody;

  /// No description provided for @aiChatInputHint.
  ///
  /// In zh, this message translates to:
  /// **'问支出、预算，或说“昨天午餐 38 元”'**
  String get aiChatInputHint;

  /// No description provided for @aiChatSend.
  ///
  /// In zh, this message translates to:
  /// **'发送'**
  String get aiChatSend;

  /// No description provided for @aiChatThinking.
  ///
  /// In zh, this message translates to:
  /// **'正在查询本地账本…'**
  String get aiChatThinking;

  /// No description provided for @aiChatUnconfiguredTitle.
  ///
  /// In zh, this message translates to:
  /// **'尚未配置模型'**
  String get aiChatUnconfiguredTitle;

  /// No description provided for @aiChatUnconfiguredBody.
  ///
  /// In zh, this message translates to:
  /// **'配置模型和 API Key 后即可对话。记账、报表和同步不受影响。'**
  String get aiChatUnconfiguredBody;

  /// No description provided for @aiChatOpenSettings.
  ///
  /// In zh, this message translates to:
  /// **'去设置'**
  String get aiChatOpenSettings;

  /// No description provided for @aiChatQuickSummary.
  ///
  /// In zh, this message translates to:
  /// **'总结本月支出'**
  String get aiChatQuickSummary;

  /// No description provided for @aiChatQuickTop.
  ///
  /// In zh, this message translates to:
  /// **'找出金额最高的五笔支出'**
  String get aiChatQuickTop;

  /// No description provided for @aiChatQuickBudget.
  ///
  /// In zh, this message translates to:
  /// **'检查预算超支'**
  String get aiChatQuickBudget;

  /// No description provided for @aiChatQuickDraft.
  ///
  /// In zh, this message translates to:
  /// **'帮我记一笔账'**
  String get aiChatQuickDraft;

  /// No description provided for @aiChatQuickReport.
  ///
  /// In zh, this message translates to:
  /// **'继续分析这份报表'**
  String get aiChatQuickReport;

  /// No description provided for @aiChatQuickReportTransactions.
  ///
  /// In zh, this message translates to:
  /// **'具体是哪几笔支出'**
  String get aiChatQuickReportTransactions;

  /// No description provided for @aiChatSourceTitle.
  ///
  /// In zh, this message translates to:
  /// **'数据来源'**
  String get aiChatSourceTitle;

  /// No description provided for @aiChatViewTransactions.
  ///
  /// In zh, this message translates to:
  /// **'查看相关流水'**
  String get aiChatViewTransactions;

  /// No description provided for @aiChatTransactionsTitle.
  ///
  /// In zh, this message translates to:
  /// **'相关流水'**
  String get aiChatTransactionsTitle;

  /// No description provided for @aiChatDraftTitle.
  ///
  /// In zh, this message translates to:
  /// **'AI 记账草稿'**
  String get aiChatDraftTitle;

  /// No description provided for @aiChatDraftConfirm.
  ///
  /// In zh, this message translates to:
  /// **'去确认并记账'**
  String get aiChatDraftConfirm;

  /// No description provided for @aiChatDraftPending.
  ///
  /// In zh, this message translates to:
  /// **'尚未写入账本，确认后会走正常记账与同步流程'**
  String get aiChatDraftPending;

  /// No description provided for @aiChatPrivacy.
  ///
  /// In zh, this message translates to:
  /// **'对话和修改计划只保存在本机。发送给模型的只有问题、周期、金额、分类和截断备注，不含账本、交易或设备 ID。'**
  String get aiChatPrivacy;

  /// No description provided for @aiChatNoConversations.
  ///
  /// In zh, this message translates to:
  /// **'还没有历史对话'**
  String get aiChatNoConversations;

  /// No description provided for @aiChatFailed.
  ///
  /// In zh, this message translates to:
  /// **'对话失败：{error}'**
  String aiChatFailed(String error);

  /// No description provided for @aiChatDelete.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get aiChatDelete;

  /// No description provided for @aiChatAskReport.
  ///
  /// In zh, this message translates to:
  /// **'询问这份报表'**
  String get aiChatAskReport;

  /// No description provided for @aiChatFollowUp.
  ///
  /// In zh, this message translates to:
  /// **'继续追问'**
  String get aiChatFollowUp;

  /// No description provided for @aiChatContextPeriod.
  ///
  /// In zh, this message translates to:
  /// **'当前范围'**
  String get aiChatContextPeriod;

  /// No description provided for @aiChatContextReport.
  ///
  /// In zh, this message translates to:
  /// **'报表上下文'**
  String get aiChatContextReport;

  /// No description provided for @aiChatContextInsight.
  ///
  /// In zh, this message translates to:
  /// **'分析上下文'**
  String get aiChatContextInsight;

  /// No description provided for @aiDraftQuickEntryTitle.
  ///
  /// In zh, this message translates to:
  /// **'来自 AI 草稿，请核对后再保存'**
  String get aiDraftQuickEntryTitle;

  /// No description provided for @aiChatDraftAmount.
  ///
  /// In zh, this message translates to:
  /// **'金额'**
  String get aiChatDraftAmount;

  /// No description provided for @aiChatDraftCategory.
  ///
  /// In zh, this message translates to:
  /// **'分类'**
  String get aiChatDraftCategory;

  /// No description provided for @aiChatDraftAccount.
  ///
  /// In zh, this message translates to:
  /// **'账户'**
  String get aiChatDraftAccount;

  /// No description provided for @aiChatActiveFilter.
  ///
  /// In zh, this message translates to:
  /// **'正在按 AI 筛选流水'**
  String get aiChatActiveFilter;

  /// No description provided for @aiChatClearFilter.
  ///
  /// In zh, this message translates to:
  /// **'清除筛选'**
  String get aiChatClearFilter;

  /// No description provided for @aiActionPlanTitle.
  ///
  /// In zh, this message translates to:
  /// **'修改计划'**
  String get aiActionPlanTitle;

  /// No description provided for @aiActionPlanMissing.
  ///
  /// In zh, this message translates to:
  /// **'修改计划不存在或已失效。'**
  String get aiActionPlanMissing;

  /// No description provided for @aiActionPlanExpiresAt.
  ///
  /// In zh, this message translates to:
  /// **'有效期至 {date} {time}'**
  String aiActionPlanExpiresAt(String date, String time);

  /// No description provided for @aiActionPlanLocalOnly.
  ///
  /// In zh, this message translates to:
  /// **'计划只保存在本机，不会同步。'**
  String get aiActionPlanLocalOnly;

  /// No description provided for @aiActionPlanExecuting.
  ///
  /// In zh, this message translates to:
  /// **'执行中…'**
  String get aiActionPlanExecuting;

  /// No description provided for @aiActionPlanRegenerate.
  ///
  /// In zh, this message translates to:
  /// **'重新生成'**
  String get aiActionPlanRegenerate;

  /// No description provided for @aiActionPlanDeleteHint.
  ///
  /// In zh, this message translates to:
  /// **'确认后只会执行本地软删除，并进入现有同步队列。'**
  String get aiActionPlanDeleteHint;

  /// No description provided for @aiActionPlanTarget.
  ///
  /// In zh, this message translates to:
  /// **'目标 {index}/{total}：{title}'**
  String aiActionPlanTarget(int index, int total, String title);

  /// No description provided for @aiActionPlanConfirmDelete.
  ///
  /// In zh, this message translates to:
  /// **'确认删除'**
  String get aiActionPlanConfirmDelete;

  /// No description provided for @aiActionPlanConfirmBatch.
  ///
  /// In zh, this message translates to:
  /// **'确认修改 {count} 笔'**
  String aiActionPlanConfirmBatch(int count);

  /// No description provided for @aiActionPlanConfirmUpdate.
  ///
  /// In zh, this message translates to:
  /// **'确认修改'**
  String get aiActionPlanConfirmUpdate;

  /// No description provided for @aiActionPlanLargeBatchTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认批量修改'**
  String get aiActionPlanLargeBatchTitle;

  /// No description provided for @aiActionPlanLargeBatchBody.
  ///
  /// In zh, this message translates to:
  /// **'本次将修改 {count} 笔交易。任意一笔数据发生变化时，整批操作都会停止。'**
  String aiActionPlanLargeBatchBody(int count);

  /// No description provided for @aiActionStatusPrepared.
  ///
  /// In zh, this message translates to:
  /// **'已准备'**
  String get aiActionStatusPrepared;

  /// No description provided for @aiActionStatusAwaitingConfirmation.
  ///
  /// In zh, this message translates to:
  /// **'待确认'**
  String get aiActionStatusAwaitingConfirmation;

  /// No description provided for @aiActionStatusExecuting.
  ///
  /// In zh, this message translates to:
  /// **'执行中'**
  String get aiActionStatusExecuting;

  /// No description provided for @aiActionStatusApplied.
  ///
  /// In zh, this message translates to:
  /// **'已完成'**
  String get aiActionStatusApplied;

  /// No description provided for @aiActionStatusCancelled.
  ///
  /// In zh, this message translates to:
  /// **'已取消'**
  String get aiActionStatusCancelled;

  /// No description provided for @aiActionStatusStale.
  ///
  /// In zh, this message translates to:
  /// **'数据已变化'**
  String get aiActionStatusStale;

  /// No description provided for @aiActionStatusFailed.
  ///
  /// In zh, this message translates to:
  /// **'执行失败'**
  String get aiActionStatusFailed;

  /// No description provided for @aiActionStatusExpired.
  ///
  /// In zh, this message translates to:
  /// **'已过期'**
  String get aiActionStatusExpired;

  /// No description provided for @aiActionFieldAmount.
  ///
  /// In zh, this message translates to:
  /// **'金额'**
  String get aiActionFieldAmount;

  /// No description provided for @aiActionFieldDescription.
  ///
  /// In zh, this message translates to:
  /// **'描述'**
  String get aiActionFieldDescription;

  /// No description provided for @aiActionFieldToAccount.
  ///
  /// In zh, this message translates to:
  /// **'转入账户'**
  String get aiActionFieldToAccount;

  /// No description provided for @aiActionAmbiguousTitle.
  ///
  /// In zh, this message translates to:
  /// **'找到多笔符合条件的交易'**
  String get aiActionAmbiguousTitle;

  /// No description provided for @aiActionAmbiguousBody.
  ///
  /// In zh, this message translates to:
  /// **'请补充日期、金额或备注后重试。多笔目标不会自动执行修改。'**
  String get aiActionAmbiguousBody;

  /// No description provided for @aiActionChooseCandidate.
  ///
  /// In zh, this message translates to:
  /// **'选择'**
  String get aiActionChooseCandidate;

  /// No description provided for @aiActionCandidateExpired.
  ///
  /// In zh, this message translates to:
  /// **'候选交易已失效，请重新查询。'**
  String get aiActionCandidateExpired;

  /// No description provided for @aiActionPlanRemoveTarget.
  ///
  /// In zh, this message translates to:
  /// **'移除此笔'**
  String get aiActionPlanRemoveTarget;

  /// No description provided for @aiActionEntityBudget.
  ///
  /// In zh, this message translates to:
  /// **'预算'**
  String get aiActionEntityBudget;

  /// No description provided for @aiActionEntityCategory.
  ///
  /// In zh, this message translates to:
  /// **'分类'**
  String get aiActionEntityCategory;

  /// No description provided for @aiActionEntityAccount.
  ///
  /// In zh, this message translates to:
  /// **'账户'**
  String get aiActionEntityAccount;

  /// No description provided for @aiActionEntityTransaction.
  ///
  /// In zh, this message translates to:
  /// **'交易'**
  String get aiActionEntityTransaction;

  /// No description provided for @aiActionEntityRecurringRule.
  ///
  /// In zh, this message translates to:
  /// **'周期记账规则'**
  String get aiActionEntityRecurringRule;

  /// No description provided for @aiActionEntityMerchantRule.
  ///
  /// In zh, this message translates to:
  /// **'商户规则'**
  String get aiActionEntityMerchantRule;

  /// No description provided for @aiActionEntityAttachment.
  ///
  /// In zh, this message translates to:
  /// **'附件'**
  String get aiActionEntityAttachment;

  /// No description provided for @aiActionMutationCreate.
  ///
  /// In zh, this message translates to:
  /// **'新增'**
  String get aiActionMutationCreate;

  /// No description provided for @aiActionMutationUpdate.
  ///
  /// In zh, this message translates to:
  /// **'修改'**
  String get aiActionMutationUpdate;

  /// No description provided for @aiActionMutationDelete.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get aiActionMutationDelete;

  /// No description provided for @aiActionDataFieldName.
  ///
  /// In zh, this message translates to:
  /// **'名称'**
  String get aiActionDataFieldName;

  /// No description provided for @aiActionDataFieldAmount.
  ///
  /// In zh, this message translates to:
  /// **'金额'**
  String get aiActionDataFieldAmount;

  /// No description provided for @aiActionDataFieldCategory.
  ///
  /// In zh, this message translates to:
  /// **'分类'**
  String get aiActionDataFieldCategory;

  /// No description provided for @aiActionDataFieldParent.
  ///
  /// In zh, this message translates to:
  /// **'父分类'**
  String get aiActionDataFieldParent;

  /// No description provided for @aiActionDataFieldType.
  ///
  /// In zh, this message translates to:
  /// **'类型'**
  String get aiActionDataFieldType;

  /// No description provided for @aiActionDataFieldDayOfMonth.
  ///
  /// In zh, this message translates to:
  /// **'每月日期'**
  String get aiActionDataFieldDayOfMonth;

  /// No description provided for @aiActionDataFieldActive.
  ///
  /// In zh, this message translates to:
  /// **'状态'**
  String get aiActionDataFieldActive;

  /// No description provided for @aiActionDataFieldNeedles.
  ///
  /// In zh, this message translates to:
  /// **'关键词'**
  String get aiActionDataFieldNeedles;

  /// No description provided for @aiActionDataFieldFileName.
  ///
  /// In zh, this message translates to:
  /// **'文件名'**
  String get aiActionDataFieldFileName;

  /// No description provided for @aiActionDataFieldCreatedAt.
  ///
  /// In zh, this message translates to:
  /// **'创建时间'**
  String get aiActionDataFieldCreatedAt;

  /// No description provided for @aiActionDataFieldAccount.
  ///
  /// In zh, this message translates to:
  /// **'账户'**
  String get aiActionDataFieldAccount;

  /// No description provided for @aiActionDataFieldToAccount.
  ///
  /// In zh, this message translates to:
  /// **'转入账户'**
  String get aiActionDataFieldToAccount;

  /// No description provided for @aiActionDataFieldDescription.
  ///
  /// In zh, this message translates to:
  /// **'描述'**
  String get aiActionDataFieldDescription;

  /// No description provided for @aiActionDataFieldDate.
  ///
  /// In zh, this message translates to:
  /// **'日期'**
  String get aiActionDataFieldDate;

  /// No description provided for @aiActionPlanConfirmCreate.
  ///
  /// In zh, this message translates to:
  /// **'确认新增'**
  String get aiActionPlanConfirmCreate;

  /// No description provided for @aiActionPlanBudgetDeleteHint.
  ///
  /// In zh, this message translates to:
  /// **'只会删除本机预算目标，不影响历史流水。'**
  String get aiActionPlanBudgetDeleteHint;

  /// No description provided for @aiActionPlanCategoryHint.
  ///
  /// In zh, this message translates to:
  /// **'分类修改会先写入本机，并进入现有同步队列。'**
  String get aiActionPlanCategoryHint;

  /// No description provided for @aiActionPlanAccountHint.
  ///
  /// In zh, this message translates to:
  /// **'账户修改会先写入本机，并进入现有同步队列。'**
  String get aiActionPlanAccountHint;

  /// No description provided for @askAiToModify.
  ///
  /// In zh, this message translates to:
  /// **'让 AI 修改'**
  String get askAiToModify;

  /// No description provided for @aiModifyTransactionPrompt.
  ///
  /// In zh, this message translates to:
  /// **'我想修改这笔交易：{date}，{description}，¥{amount}，分类：{category}，账户：{account}。'**
  String aiModifyTransactionPrompt(String date, String description,
      String amount, String category, String account);

  /// No description provided for @aiChatReasoning.
  ///
  /// In zh, this message translates to:
  /// **'思考'**
  String get aiChatReasoning;

  /// No description provided for @aiChatReasoningFast.
  ///
  /// In zh, this message translates to:
  /// **'快速'**
  String get aiChatReasoningFast;

  /// No description provided for @aiChatReasoningBalanced.
  ///
  /// In zh, this message translates to:
  /// **'标准'**
  String get aiChatReasoningBalanced;

  /// No description provided for @aiChatReasoningDeep.
  ///
  /// In zh, this message translates to:
  /// **'深入'**
  String get aiChatReasoningDeep;

  /// No description provided for @aiChatReasoningStrict.
  ///
  /// In zh, this message translates to:
  /// **'严谨'**
  String get aiChatReasoningStrict;

  /// No description provided for @aiChatReasoningFastSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'简单查询、单笔草稿和明确的小修改，禁止复杂批量计划。'**
  String get aiChatReasoningFastSubtitle;

  /// No description provided for @aiChatReasoningBalancedSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'日常记账的默认档位，兼顾速度和校验。'**
  String get aiChatReasoningBalancedSubtitle;

  /// No description provided for @aiChatReasoningDeepSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'多条件查询、批量修改和复杂交易，可分步核对。'**
  String get aiChatReasoningDeepSubtitle;

  /// No description provided for @aiChatReasoningStrictSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'高金额、复杂分录和跨实体计划，增加只读预检。'**
  String get aiChatReasoningStrictSubtitle;

  /// No description provided for @aiChatReasoningBudget.
  ///
  /// In zh, this message translates to:
  /// **'{rounds} 轮 · {seconds} 秒超时'**
  String aiChatReasoningBudget(int rounds, int seconds);

  /// No description provided for @aiChatPolicyWrite.
  ///
  /// In zh, this message translates to:
  /// **'写入'**
  String get aiChatPolicyWrite;

  /// No description provided for @aiChatPolicyMemory.
  ///
  /// In zh, this message translates to:
  /// **'记忆'**
  String get aiChatPolicyMemory;

  /// No description provided for @aiChatPolicyToolBudget.
  ///
  /// In zh, this message translates to:
  /// **'工具预算：{rounds} 轮'**
  String aiChatPolicyToolBudget(int rounds);

  /// No description provided for @aiChatMemoryOff.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get aiChatMemoryOff;

  /// No description provided for @aiChatMemoryConversation.
  ///
  /// In zh, this message translates to:
  /// **'当前对话'**
  String get aiChatMemoryConversation;

  /// No description provided for @aiChatMemoryBook.
  ///
  /// In zh, this message translates to:
  /// **'当前账本'**
  String get aiChatMemoryBook;

  /// No description provided for @aiChatMemoryAllBooks.
  ///
  /// In zh, this message translates to:
  /// **'所有账本'**
  String get aiChatMemoryAllBooks;

  /// No description provided for @aiActionPlanLocked.
  ///
  /// In zh, this message translates to:
  /// **'应用已锁定，未执行修改。'**
  String get aiActionPlanLocked;

  /// No description provided for @aiActionPlanBiometricReason.
  ///
  /// In zh, this message translates to:
  /// **'确认高风险账本修改'**
  String get aiActionPlanBiometricReason;

  /// No description provided for @aiActionPlanBiometricBlocked.
  ///
  /// In zh, this message translates to:
  /// **'身份验证未通过或不可用，未执行修改。'**
  String get aiActionPlanBiometricBlocked;

  /// No description provided for @aiRunProgressThinking.
  ///
  /// In zh, this message translates to:
  /// **'正在执行…'**
  String get aiRunProgressThinking;

  /// No description provided for @aiRunProgressWaiting.
  ///
  /// In zh, this message translates to:
  /// **'等待确认'**
  String get aiRunProgressWaiting;

  /// No description provided for @aiRunProgressWaitingHint.
  ///
  /// In zh, this message translates to:
  /// **'确认或取消前不会写入账本。'**
  String get aiRunProgressWaitingHint;

  /// No description provided for @aiRunProgressStopping.
  ///
  /// In zh, this message translates to:
  /// **'正在停止…'**
  String get aiRunProgressStopping;

  /// No description provided for @aiRunProgressPaused.
  ///
  /// In zh, this message translates to:
  /// **'任务已暂停，可继续任务'**
  String get aiRunProgressPaused;

  /// No description provided for @aiRunProgressFailed.
  ///
  /// In zh, this message translates to:
  /// **'执行未完成'**
  String get aiRunProgressFailed;

  /// No description provided for @aiRunProgressTools.
  ///
  /// In zh, this message translates to:
  /// **'工具 {used} / {limit}'**
  String aiRunProgressTools(int used, int limit);

  /// No description provided for @aiRunProgressCompletedSteps.
  ///
  /// In zh, this message translates to:
  /// **'已完成 {count} 步'**
  String aiRunProgressCompletedSteps(int count);

  /// No description provided for @aiRunProgressStop.
  ///
  /// In zh, this message translates to:
  /// **'停止'**
  String get aiRunProgressStop;

  /// No description provided for @aiRunProgressContinue.
  ///
  /// In zh, this message translates to:
  /// **'继续任务'**
  String get aiRunProgressContinue;

  /// No description provided for @aiRunProgressToolPlan.
  ///
  /// In zh, this message translates to:
  /// **'生成修改计划'**
  String get aiRunProgressToolPlan;

  /// No description provided for @aiRunProgressToolMemory.
  ///
  /// In zh, this message translates to:
  /// **'检索记忆'**
  String get aiRunProgressToolMemory;

  /// No description provided for @aiRunProgressToolBudget.
  ///
  /// In zh, this message translates to:
  /// **'查询预算'**
  String get aiRunProgressToolBudget;

  /// No description provided for @aiRunProgressToolCategories.
  ///
  /// In zh, this message translates to:
  /// **'查询分类'**
  String get aiRunProgressToolCategories;

  /// No description provided for @aiRunProgressToolAccounts.
  ///
  /// In zh, this message translates to:
  /// **'查询账户余额'**
  String get aiRunProgressToolAccounts;

  /// No description provided for @aiRunProgressToolTransactions.
  ///
  /// In zh, this message translates to:
  /// **'查询流水'**
  String get aiRunProgressToolTransactions;

  /// No description provided for @aiRunProgressToolCheck.
  ///
  /// In zh, this message translates to:
  /// **'检查账本'**
  String get aiRunProgressToolCheck;

  /// No description provided for @aiRunProgressToolOther.
  ///
  /// In zh, this message translates to:
  /// **'处理账本操作'**
  String get aiRunProgressToolOther;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
