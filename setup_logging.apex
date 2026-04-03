Id guestUserId = '005fs000000Ead7AAC'; // From previous Site query
Datetime now = Datetime.now();
TraceFlag tf = new TraceFlag();
tf.ActorId = guestUserId;
tf.StartDate = now;
tf.ExpirationDate = now.addHours(1);
tf.IntegeratedValueId = [SELECT Id FROM DebugLevel WHERE DeveloperName = 'SFDC_DevConsole' LIMIT 1].Id;
tf.TracedEntityId = guestUserId;
tf.LogType = 'USER_DEBUG';
insert tf;
System.debug('TraceFlag created for Guest User 005fs000000Ead7AAC');
